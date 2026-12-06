-- Creates the StockMarketDW data warehouse: a star schema with the fact table
-- Transaction_ and the dimensions Junk, Company, Broker, Date and Time.
-- Running it again drops and recreates the tables.

USE master;
GO
IF DB_ID('StockMarketDW') IS NULL
    CREATE DATABASE StockMarketDW;
GO
USE StockMarketDW;
GO

DROP TABLE IF EXISTS Transaction_, Junk, Company, Broker, [Date], [Time],
                     BrokerFee, BeforeHolidayDay, BeforeHolidayWeek;
GO

-- Flags that describe the day of a transaction on the market as a whole.
CREATE TABLE Junk
(
    id_junk          INT PRIMARY KEY,
    before_debut_day BIT,   -- a company has its debut on the next day
    debut_day        BIT    -- a company has its debut on this day
);

-- Slowly changing dimension, type 2: a change of the segment or of the
-- transaction number category closes the current row and adds a new one.
CREATE TABLE Company
(
    id_company                  INT IDENTITY(1, 1) PRIMARY KEY,
    shortcut                    VARCHAR(10),
    transaction_number_category VARCHAR(256),
    segment                     VARCHAR(256),
    change_start_month          INT,
    change_start_year           INT,
    change_end_month            INT,
    change_end_year             INT,
    is_Current                  BIT
);

CREATE TABLE Broker
(
    broker_surkey            INT IDENTITY(1, 1) PRIMARY KEY,
    id_broker                INT,
    provision_level_category VARCHAR(256)
);

CREATE TABLE [Date]
(
    id_date             INT IDENTITY(1, 1) PRIMARY KEY,
    [date]              DATE,
    day_of_week         VARCHAR(256),
    day_of_week_no      INT,
    [month]             VARCHAR(256),
    month_no            INT,
    before_holiday_day  BIT,
    before_holiday_week BIT,
    [year]              INT
);

CREATE TABLE [Time]
(
    id_time     INT PRIMARY KEY,
    time_of_day VARCHAR(256)
);

-- One row for each side of a transaction: the buy order and the sale order
-- each pay their own broker.
CREATE TABLE Transaction_
(
    turnover       FLOAT,
    cost           FLOAT,
    volume         INT,
    id_junk        INT NOT NULL REFERENCES Junk,
    id_company     INT NOT NULL REFERENCES Company,
    broker_surkey  INT NOT NULL REFERENCES Broker,
    id_date        INT NOT NULL REFERENCES [Date],
    id_time        INT NOT NULL REFERENCES [Time],
    id_order       INT,
    id_transaction INT NOT NULL,
    side           VARCHAR(4) NOT NULL,   -- BUY or SELL
    PRIMARY KEY (id_transaction, side)
);

-- Staging table for the brokers' fee file, which comes from outside the
-- source database.
CREATE TABLE BrokerFee
(
    id        INT PRIMARY KEY,
    name      VARCHAR(256),
    address   VARCHAR(256),
    contact   VARCHAR(256),
    provision DECIMAL(5, 2)   -- percent of the turnover
);

-- Holiday calendar for the Date dimension.
CREATE TABLE BeforeHolidayDay ([date] DATE PRIMARY KEY);
CREATE TABLE BeforeHolidayWeek ([date] DATE PRIMARY KEY);
GO
