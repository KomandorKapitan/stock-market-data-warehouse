-- Fills the Junk and Time dimensions. Their content is fixed, so only missing
-- rows are added. The row with the key -1 stands for an unknown value.

USE StockMarketDW;
GO

INSERT INTO Junk (id_junk, before_debut_day, debut_day)
SELECT v.id_junk, v.before_debut_day, v.debut_day
FROM (VALUES (1, 1, 0),
             (2, 1, 1),
             (3, 0, 1),
             (4, 0, 0),
             (-1, NULL, NULL)) AS v (id_junk, before_debut_day, debut_day)
WHERE NOT EXISTS (SELECT 1 FROM Junk WHERE Junk.id_junk = v.id_junk);

INSERT INTO [Time] (id_time, time_of_day)
SELECT v.id_time, v.time_of_day
FROM (VALUES (0, 'MORNING'),
             (1, 'NOON'),
             (2, 'AFTERNOON'),
             (-1, NULL)) AS v (id_time, time_of_day)
WHERE NOT EXISTS (SELECT 1 FROM [Time] WHERE [Time].id_time = v.id_time);
GO
