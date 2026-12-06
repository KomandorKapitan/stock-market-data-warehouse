-- Scenario: a company moves to another segment and then trades again.
--
-- Expected: the current Company row is closed, a new current row carries the
-- new segment, the new transaction points at the new row and the facts loaded
-- before keep pointing at the old one.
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
DECLARE @Shortcut VARCHAR(10);
DECLARE @OldSegment VARCHAR(64);
SELECT @Shortcut = shortcut, @OldSegment = segment FROM Company WHERE id = @CompanyId;
DECLARE @NewSegment VARCHAR(64) = CASE WHEN @OldSegment = 'Healthcare' THEN 'Energy' ELSE 'Healthcare' END;

DECLARE @BuyId INT = (SELECT MIN(id) FROM BuyOrder WHERE company_id = @CompanyId);
DECLARE @SaleId INT = (SELECT MIN(id) FROM SaleOrder WHERE company_id = @CompanyId);
DECLARE @ShareId INT = (SELECT MIN(id) FROM Share WHERE company_id = @CompanyId);
DECLARE @TransactionId INT = (SELECT MAX(id) + 1 FROM StockTransaction);
DECLARE @LinkId INT = (SELECT MAX(id) + 1 FROM ShareInTransaction);
DECLARE @Moment DATETIME2(0) = (SELECT MAX(date_and_time) FROM StockTransaction);

DROP TABLE IF EXISTS #Scenario;
SELECT @Shortcut AS shortcut,
       @NewSegment AS new_segment,
       @TransactionId AS transaction_id,
       (SELECT id_company FROM StockMarketDW.dbo.Company
        WHERE shortcut = @Shortcut AND is_Current = 1) AS old_version,
       (SELECT COUNT(*) FROM StockMarketDW.dbo.Transaction_ AS fact
        JOIN StockMarketDW.dbo.Company AS version ON version.id_company = fact.id_company
        WHERE version.shortcut = @Shortcut AND version.is_Current = 1) AS old_facts
INTO #Scenario;

UPDATE Company SET segment = @NewSegment WHERE id = @CompanyId;
INSERT INTO StockTransaction (id, amount_of_shares, date_and_time, price, buy_id, sale_id)
VALUES (@TransactionId, 1, @Moment, 10.00, @BuyId, @SaleId);
INSERT INTO ShareInTransaction (id, share_id, transaction_id)
VALUES (@LinkId, @ShareId, @TransactionId);
GO

:r sql\etl\run_etl.sql

USE StockMarketDW;
GO
SET NOCOUNT ON;

IF EXISTS (SELECT 1 FROM Company AS version
           JOIN #Scenario AS scenario ON scenario.old_version = version.id_company
           WHERE version.is_Current = 0
             AND version.change_end_month IS NOT NULL AND version.change_end_year IS NOT NULL)
    PRINT 'PASSED: the old Company row is closed';
ELSE
    RAISERROR('FAILED: the old Company row is not closed', 16, 1);

IF (SELECT COUNT(*) FROM Company AS version
    JOIN #Scenario AS scenario ON scenario.shortcut = version.shortcut
    WHERE version.is_Current = 1 AND version.segment = scenario.new_segment
      AND version.id_company <> scenario.old_version) = 1
   AND (SELECT COUNT(*) FROM Company AS version
        JOIN #Scenario AS scenario ON scenario.shortcut = version.shortcut
        WHERE version.is_Current = 1) = 1
    PRINT 'PASSED: one new current Company row carries the new segment';
ELSE
    RAISERROR('FAILED: expected exactly one current Company row with the new segment', 16, 1);

IF (SELECT COUNT(*) FROM Transaction_ AS fact
    JOIN #Scenario AS scenario ON scenario.transaction_id = fact.id_transaction
    JOIN Company AS version ON version.id_company = fact.id_company
    WHERE version.is_Current = 1 AND version.shortcut = scenario.shortcut) = 2
    PRINT 'PASSED: the new transaction points at the new Company row';
ELSE
    RAISERROR('FAILED: the new transaction does not point at the new Company row', 16, 1);

IF (SELECT COUNT(*) FROM Transaction_ AS fact
    JOIN #Scenario AS scenario ON scenario.old_version = fact.id_company)
   = (SELECT old_facts FROM #Scenario)
    PRINT 'PASSED: the earlier facts still point at the old Company row';
ELSE
    RAISERROR('FAILED: the earlier facts no longer point at the old Company row', 16, 1);

DROP TABLE #Scenario;
GO
