-- Fills the Broker dimension. The provision level comes from the brokers' fee
-- file, which is staged in BrokerFee and joined with the brokers of the source
-- database.
--
-- sqlcmd variable: SnapshotDir - the directory with broker_fees.csv, as seen
-- by the SQL Server service.

USE StockMarketDW;
GO
SET NOCOUNT ON;

TRUNCATE TABLE BrokerFee;
BULK INSERT BrokerFee FROM '$(SnapshotDir)\broker_fees.csv'
    WITH (FORMAT = 'CSV', FIRSTROW = 2, CODEPAGE = '65001');

IF NOT EXISTS (SELECT 1 FROM Broker WHERE broker_surkey = -1)
BEGIN
    SET IDENTITY_INSERT Broker ON;
    INSERT INTO Broker (broker_surkey, id_broker, provision_level_category)
    VALUES (-1, NULL, NULL);
    SET IDENTITY_INSERT Broker OFF;
END

-- A broker whose provision level changed is updated in place (type 1).
MERGE Broker AS target
USING (SELECT broker.id AS id_broker,
              CASE
                  WHEN fee.provision > 0 AND fee.provision < 0.1 THEN 'small'
                  WHEN fee.provision > 0.3 THEN 'big'
                  ELSE 'normal'
              END AS provision_level_category
       FROM StockMarket.dbo.Broker AS broker
       JOIN BrokerFee AS fee ON fee.id = broker.id) AS source
ON target.id_broker = source.id_broker
WHEN MATCHED AND target.provision_level_category <> source.provision_level_category THEN
    UPDATE SET provision_level_category = source.provision_level_category
WHEN NOT MATCHED BY TARGET THEN
    INSERT (id_broker, provision_level_category)
    VALUES (source.id_broker, source.provision_level_category);
GO
