-- Loads one snapshot of generated CSV files into the StockMarket database.
--
-- sqlcmd variable: SnapshotDir - the directory with the snapshot's CSV files,
-- as seen by the SQL Server service.
--
-- Participants, companies, brokers and shares are upserted, because a later
-- snapshot carries their changed rows. Orders and transactions are appended.

USE StockMarket;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

DROP TABLE IF EXISTS #Participant, #Company, #Broker, #Share;
SELECT * INTO #Participant FROM StockExchangeParticipant WHERE 1 = 0;
SELECT * INTO #Company FROM Company WHERE 1 = 0;
SELECT * INTO #Broker FROM Broker WHERE 1 = 0;
SELECT * INTO #Share FROM Share WHERE 1 = 0;

BULK INSERT #Participant FROM '$(SnapshotDir)\participant.csv'
    WITH (FORMAT = 'CSV', FIRSTROW = 2, CODEPAGE = '65001');
BULK INSERT #Company FROM '$(SnapshotDir)\company.csv'
    WITH (FORMAT = 'CSV', FIRSTROW = 2, CODEPAGE = '65001');
BULK INSERT #Broker FROM '$(SnapshotDir)\broker.csv'
    WITH (FORMAT = 'CSV', FIRSTROW = 2, CODEPAGE = '65001');
BULK INSERT #Share FROM '$(SnapshotDir)\share.csv'
    WITH (FORMAT = 'CSV', FIRSTROW = 2, CODEPAGE = '65001');

BEGIN TRANSACTION;

MERGE StockExchangeParticipant AS target
USING #Participant AS source ON target.id = source.id
WHEN MATCHED THEN
    UPDATE SET join_date = source.join_date,
               status = source.status,
               address = source.address,
               bank_account_number = source.bank_account_number,
               name = source.name,
               surname = source.surname
WHEN NOT MATCHED BY TARGET THEN
    INSERT (id, join_date, status, address, bank_account_number, name, surname)
    VALUES (source.id, source.join_date, source.status, source.address,
            source.bank_account_number, source.name, source.surname);

MERGE Company AS target
USING #Company AS source ON target.id = source.id
WHEN MATCHED THEN
    UPDATE SET shortcut = source.shortcut,
               join_date = source.join_date,
               status = source.status,
               segment = source.segment
WHEN NOT MATCHED BY TARGET THEN
    INSERT (id, shortcut, join_date, status, segment)
    VALUES (source.id, source.shortcut, source.join_date, source.status, source.segment);

MERGE Broker AS target
USING #Broker AS source ON target.id = source.id
WHEN MATCHED THEN
    UPDATE SET join_date = source.join_date,
               name = source.name
WHEN NOT MATCHED BY TARGET THEN
    INSERT (id, join_date, name)
    VALUES (source.id, source.join_date, source.name);

MERGE Share AS target
USING #Share AS source ON target.id = source.id
WHEN MATCHED THEN
    UPDATE SET company_id = source.company_id,
               participant_id = source.participant_id
WHEN NOT MATCHED BY TARGET THEN
    INSERT (id, company_id, participant_id)
    VALUES (source.id, source.company_id, source.participant_id);

BULK INSERT BuyOrder FROM '$(SnapshotDir)\buy_order.csv'
    WITH (FORMAT = 'CSV', FIRSTROW = 2, CODEPAGE = '65001', CHECK_CONSTRAINTS);
BULK INSERT SaleOrder FROM '$(SnapshotDir)\sale_order.csv'
    WITH (FORMAT = 'CSV', FIRSTROW = 2, CODEPAGE = '65001', CHECK_CONSTRAINTS);
BULK INSERT StockTransaction FROM '$(SnapshotDir)\transaction.csv'
    WITH (FORMAT = 'CSV', FIRSTROW = 2, CODEPAGE = '65001', CHECK_CONSTRAINTS);
BULK INSERT ShareInTransaction FROM '$(SnapshotDir)\share_in_transaction.csv'
    WITH (FORMAT = 'CSV', FIRSTROW = 2, CODEPAGE = '65001', CHECK_CONSTRAINTS);

COMMIT TRANSACTION;

DROP TABLE #Participant, #Company, #Broker, #Share;
GO

SELECT 'StockExchangeParticipant' AS [table], COUNT(*) AS [rows] FROM StockExchangeParticipant
UNION ALL SELECT 'Company', COUNT(*) FROM Company
UNION ALL SELECT 'Broker', COUNT(*) FROM Broker
UNION ALL SELECT 'Share', COUNT(*) FROM Share
UNION ALL SELECT 'BuyOrder', COUNT(*) FROM BuyOrder
UNION ALL SELECT 'SaleOrder', COUNT(*) FROM SaleOrder
UNION ALL SELECT 'StockTransaction', COUNT(*) FROM StockTransaction
UNION ALL SELECT 'ShareInTransaction', COUNT(*) FROM ShareInTransaction;
GO
