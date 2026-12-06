-- Fills the Company dimension (slowly changing, type 2).
--
-- A company is described by its segment and by the number of its transactions
-- in the latest month of the source data. When either changes, the current
-- row is closed and a new current row is added, so facts loaded earlier keep
-- pointing at the description that was valid when they were loaded.

USE StockMarketDW;
GO
SET NOCOUNT ON;

IF NOT EXISTS (SELECT 1 FROM Company WHERE id_company = -1)
BEGIN
    SET IDENTITY_INSERT Company ON;
    INSERT INTO Company (id_company, shortcut, transaction_number_category, segment,
                         change_start_month, change_start_year, change_end_month, change_end_year, is_Current)
    VALUES (-1, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL);
    SET IDENTITY_INSERT Company OFF;
END

DECLARE @LastDate DATE = (SELECT MAX(CAST(date_and_time AS DATE)) FROM StockMarket.dbo.StockTransaction);
DECLARE @Month INT = MONTH(@LastDate);
DECLARE @Year INT = YEAR(@LastDate);

-- The companies as the source database describes them now.
DROP TABLE IF EXISTS #CompanySource;
SELECT company.shortcut,
       CAST(company.segment AS VARCHAR(256)) AS segment,
       CAST(CASE
                WHEN COALESCE(monthly.transactions, 0) <= 10 THEN 'few'
                WHEN monthly.transactions <= 100 THEN 'some'
                WHEN monthly.transactions <= 1000 THEN 'normal'
                ELSE 'a lot'
            END AS VARCHAR(256)) AS transaction_number_category
INTO #CompanySource
FROM StockMarket.dbo.Company AS company
LEFT JOIN (SELECT share.company_id, COUNT(DISTINCT trans.id) AS transactions
           FROM StockMarket.dbo.StockTransaction AS trans
           JOIN StockMarket.dbo.ShareInTransaction AS link ON link.transaction_id = trans.id
           JOIN StockMarket.dbo.Share AS share ON share.id = link.share_id
           WHERE YEAR(trans.date_and_time) = @Year AND MONTH(trans.date_and_time) = @Month
           GROUP BY share.company_id) AS monthly ON monthly.company_id = company.id;

-- Close the current rows of the companies that changed.
UPDATE dimension
SET is_Current = 0,
    change_end_month = @Month,
    change_end_year = @Year
FROM Company AS dimension
JOIN #CompanySource AS source ON source.shortcut = dimension.shortcut
WHERE dimension.is_Current = 1
  AND (dimension.segment <> source.segment
       OR dimension.transaction_number_category <> source.transaction_number_category);

-- Add a current row for the new companies and for the ones just closed.
INSERT INTO Company (shortcut, transaction_number_category, segment,
                     change_start_month, change_start_year, change_end_month, change_end_year, is_Current)
SELECT source.shortcut, source.transaction_number_category, source.segment,
       @Month, @Year, NULL, NULL, 1
FROM #CompanySource AS source
WHERE NOT EXISTS (SELECT 1 FROM Company AS dimension
                  WHERE dimension.shortcut = source.shortcut AND dimension.is_Current = 1);

DROP TABLE #CompanySource;
GO
