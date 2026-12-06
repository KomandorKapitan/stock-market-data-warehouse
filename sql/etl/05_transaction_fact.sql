-- Loads the fact table Transaction_. Every source transaction gives two facts,
-- one for the buy order and one for the sale order, each with the broker of
-- its own order. Transactions that are already in the warehouse are skipped,
-- so the script can be run after every load of the source database.
--
-- Run it after the dimension scripts: a fact gets the keys of the dimension
-- rows that are current at load time, and -1 where a value is unknown.

USE StockMarketDW;
GO
SET NOCOUNT ON;

-- The days on which a company had its debut.
DROP TABLE IF EXISTS #DebutDay;
SELECT DISTINCT CAST(join_date AS DATE) AS debut
INTO #DebutDay
FROM StockMarket.dbo.Company
WHERE join_date IS NOT NULL;

WITH TransactionCompany AS
(
    -- The company whose shares the transaction was made on.
    SELECT link.transaction_id, MIN(share.company_id) AS company_id
    FROM StockMarket.dbo.ShareInTransaction AS link
    JOIN StockMarket.dbo.Share AS share ON share.id = link.share_id
    GROUP BY link.transaction_id
),
OrderSide AS
(
    SELECT trans.id AS id_transaction, 'BUY' AS side, trans.buy_id AS id_order, orders.broker_id,
           trans.amount_of_shares, trans.price, trans.date_and_time
    FROM StockMarket.dbo.StockTransaction AS trans
    JOIN StockMarket.dbo.BuyOrder AS orders ON orders.id = trans.buy_id
    UNION ALL
    SELECT trans.id, 'SELL', trans.sale_id, orders.broker_id,
           trans.amount_of_shares, trans.price, trans.date_and_time
    FROM StockMarket.dbo.StockTransaction AS trans
    JOIN StockMarket.dbo.SaleOrder AS orders ON orders.id = trans.sale_id
)
INSERT INTO Transaction_ (turnover, cost, volume, id_junk, id_company, broker_surkey,
                          id_date, id_time, id_order, id_transaction, side)
SELECT leg.amount_of_shares * leg.price,
       -- The broker's provision is a percentage of the turnover.
       leg.amount_of_shares * leg.price * fee.provision / 100,
       leg.amount_of_shares,
       CASE WHEN leg.date_and_time IS NULL THEN -1 ELSE junk.id_junk END,
       COALESCE(company.id_company, -1),
       COALESCE(broker.broker_surkey, -1),
       COALESCE(dates.id_date, -1),
       COALESCE(times.id_time, -1),
       leg.id_order,
       leg.id_transaction,
       leg.side
FROM OrderSide AS leg
LEFT JOIN TransactionCompany AS traded ON traded.transaction_id = leg.id_transaction
LEFT JOIN StockMarket.dbo.Company AS source_company ON source_company.id = traded.company_id
LEFT JOIN Company AS company ON company.shortcut = source_company.shortcut AND company.is_Current = 1
LEFT JOIN Broker AS broker ON broker.id_broker = leg.broker_id
LEFT JOIN BrokerFee AS fee ON fee.id = leg.broker_id
LEFT JOIN [Date] AS dates ON dates.[date] = CAST(leg.date_and_time AS DATE)
LEFT JOIN [Time] AS times ON times.time_of_day =
    CASE
        WHEN CAST(leg.date_and_time AS TIME) < '08:00:00' THEN 'MORNING'
        WHEN CAST(leg.date_and_time AS TIME) < '12:00:00' THEN 'NOON'
        WHEN CAST(leg.date_and_time AS TIME) >= '12:00:00' THEN 'AFTERNOON'
    END
LEFT JOIN #DebutDay AS debut_today ON debut_today.debut = CAST(leg.date_and_time AS DATE)
LEFT JOIN #DebutDay AS debut_tomorrow ON debut_tomorrow.debut = DATEADD(day, 1, CAST(leg.date_and_time AS DATE))
LEFT JOIN Junk AS junk
    ON junk.debut_day = CASE WHEN debut_today.debut IS NULL THEN 0 ELSE 1 END
   AND junk.before_debut_day = CASE WHEN debut_tomorrow.debut IS NULL THEN 0 ELSE 1 END
WHERE NOT EXISTS (SELECT 1 FROM Transaction_ AS loaded
                  WHERE loaded.id_transaction = leg.id_transaction AND loaded.side = leg.side);

DROP TABLE #DebutDay;
GO
