-- Scenario: a transaction arrives without its date and time.
--
-- Expected: both of its facts are loaded with the unknown member (-1) of the
-- Date, Time and Junk dimensions, and with a known company and broker.
--
-- The scenario changes the source database and reruns the ETL. Run it with
-- sqlcmd from the root of the repository, with the same SnapshotDir as the
-- last ETL run.

USE StockMarket;
GO
SET NOCOUNT ON;

DECLARE @CompanyId INT =
    (SELECT MIN(company.id)
     FROM Company AS company
     WHERE EXISTS (SELECT 1 FROM BuyOrder WHERE company_id = company.id)
       AND EXISTS (SELECT 1 FROM SaleOrder WHERE company_id = company.id)
       AND EXISTS (SELECT 1 FROM Share WHERE company_id = company.id));
DECLARE @BuyId INT = (SELECT MIN(id) FROM BuyOrder WHERE company_id = @CompanyId);
DECLARE @SaleId INT = (SELECT MIN(id) FROM SaleOrder WHERE company_id = @CompanyId);
DECLARE @ShareId INT = (SELECT MIN(id) FROM Share WHERE company_id = @CompanyId);
DECLARE @TransactionId INT = (SELECT MAX(id) + 1 FROM StockTransaction);
DECLARE @LinkId INT = (SELECT MAX(id) + 1 FROM ShareInTransaction);

DROP TABLE IF EXISTS #Scenario;
SELECT @TransactionId AS transaction_id INTO #Scenario;

INSERT INTO StockTransaction (id, amount_of_shares, date_and_time, price, buy_id, sale_id)
VALUES (@TransactionId, 1, NULL, 10.00, @BuyId, @SaleId);
INSERT INTO ShareInTransaction (id, share_id, transaction_id)
VALUES (@LinkId, @ShareId, @TransactionId);
GO

:r sql\etl\run_etl.sql

USE StockMarketDW;
GO
SET NOCOUNT ON;

IF (SELECT COUNT(*) FROM Transaction_ AS fact
    JOIN #Scenario AS scenario ON scenario.transaction_id = fact.id_transaction
    WHERE fact.id_date = -1 AND fact.id_time = -1 AND fact.id_junk = -1) = 2
    PRINT 'PASSED: both facts use the unknown date, time and junk members';
ELSE
    RAISERROR('FAILED: the facts of the undated transaction do not use the unknown members', 16, 1);

IF (SELECT COUNT(*) FROM Transaction_ AS fact
    JOIN #Scenario AS scenario ON scenario.transaction_id = fact.id_transaction
    WHERE fact.id_company <> -1 AND fact.broker_surkey <> -1) = 2
    PRINT 'PASSED: both facts have a known company and broker';
ELSE
    RAISERROR('FAILED: the facts of the undated transaction lost their company or broker', 16, 1);

DROP TABLE #Scenario;
GO
