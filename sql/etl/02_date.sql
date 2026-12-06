-- Fills the Date dimension with every day between the first and the last
-- transaction in the source database. Days that are already there are kept.

USE StockMarketDW;
GO
SET NOCOUNT ON;
-- English day and month names, weeks starting on Monday.
SET LANGUAGE us_english;
SET DATEFIRST 1;

IF NOT EXISTS (SELECT 1 FROM [Date] WHERE id_date = -1)
BEGIN
    SET IDENTITY_INSERT [Date] ON;
    INSERT INTO [Date] (id_date, [date], day_of_week, day_of_week_no, [month], month_no,
                        before_holiday_day, before_holiday_week, [year])
    VALUES (-1, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL);
    SET IDENTITY_INSERT [Date] OFF;
END

DECLARE @CurrentDate DATE;
DECLARE @EndDate DATE;
SELECT @CurrentDate = MIN(CAST(date_and_time AS DATE)),
       @EndDate = MAX(CAST(date_and_time AS DATE))
FROM StockMarket.dbo.StockTransaction;

WHILE @CurrentDate <= @EndDate
BEGIN
    INSERT INTO [Date] ([date], day_of_week, day_of_week_no, [month], month_no,
                        before_holiday_day, before_holiday_week, [year])
    SELECT @CurrentDate,
           DATENAME(weekday, @CurrentDate),
           DATEPART(weekday, @CurrentDate),
           DATENAME(month, @CurrentDate),
           MONTH(@CurrentDate),
           CASE WHEN EXISTS (SELECT 1 FROM BeforeHolidayDay WHERE [date] = @CurrentDate) THEN 1 ELSE 0 END,
           CASE WHEN EXISTS (SELECT 1 FROM BeforeHolidayWeek WHERE [date] = @CurrentDate) THEN 1 ELSE 0 END,
           YEAR(@CurrentDate)
    WHERE NOT EXISTS (SELECT 1 FROM [Date] WHERE [date] = @CurrentDate);

    SET @CurrentDate = DATEADD(day, 1, @CurrentDate);
END
GO
