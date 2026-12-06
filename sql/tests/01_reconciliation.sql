-- Compares the warehouse with the source database after an ETL run.
-- Changes nothing. Every check prints PASSED or raises an error.

USE StockMarketDW;
GO
SET NOCOUNT ON;

DECLARE @Transactions INT = (SELECT COUNT(*) FROM StockMarket.dbo.StockTransaction);
DECLARE @Facts INT = (SELECT COUNT(*) FROM Transaction_);
IF @Facts = 2 * @Transactions
    PRINT 'PASSED: two facts for every source transaction';
ELSE
    RAISERROR('FAILED: %d facts for %d source transactions', 16, 1, @Facts, @Transactions);

DECLARE @SourceVolume BIGINT = (SELECT SUM(CAST(amount_of_shares AS BIGINT)) FROM StockMarket.dbo.StockTransaction);
DECLARE @FactVolume BIGINT = (SELECT SUM(CAST(volume AS BIGINT)) FROM Transaction_);
IF @FactVolume = 2 * @SourceVolume
    PRINT 'PASSED: the volume of the facts matches the source';
ELSE
    RAISERROR('FAILED: the volume of the facts does not match the source', 16, 1);

DECLARE @SourceTurnover FLOAT = (SELECT SUM(CAST(amount_of_shares * price AS FLOAT)) FROM StockMarket.dbo.StockTransaction);
DECLARE @FactTurnover FLOAT = (SELECT SUM(turnover) FROM Transaction_);
IF ABS(@FactTurnover - 2 * @SourceTurnover) <= 0.000001 * @SourceTurnover
    PRINT 'PASSED: the turnover of the facts matches the source';
ELSE
    RAISERROR('FAILED: the turnover of the facts does not match the source', 16, 1);

IF (SELECT COUNT(*) FROM Company WHERE is_Current = 1) = (SELECT COUNT(*) FROM StockMarket.dbo.Company)
   AND NOT EXISTS (SELECT shortcut FROM Company WHERE is_Current = 1 GROUP BY shortcut HAVING COUNT(*) > 1)
    PRINT 'PASSED: one current row for every source company';
ELSE
    RAISERROR('FAILED: the current Company rows do not match the source companies', 16, 1);

IF (SELECT COUNT(*) FROM Broker WHERE broker_surkey <> -1) = (SELECT COUNT(*) FROM StockMarket.dbo.Broker)
    PRINT 'PASSED: one row for every source broker';
ELSE
    RAISERROR('FAILED: the Broker rows do not match the source brokers', 16, 1);

IF NOT EXISTS (SELECT 1
               FROM StockMarket.dbo.StockTransaction AS trans
               JOIN Transaction_ AS fact ON fact.id_transaction = trans.id
               WHERE trans.date_and_time IS NOT NULL
                 AND (fact.id_date = -1 OR fact.id_time = -1 OR fact.id_junk = -1
                      OR fact.id_company = -1 OR fact.broker_surkey = -1))
    PRINT 'PASSED: no dated transaction has an unknown dimension key';
ELSE
    RAISERROR('FAILED: a dated transaction has an unknown dimension key', 16, 1);
GO
