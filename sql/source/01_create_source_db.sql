-- Creates the StockMarket source database: the operational system of the
-- exchange. Running it again drops and recreates the tables.

USE master;
GO
IF DB_ID('StockMarket') IS NULL
    CREATE DATABASE StockMarket;
GO
USE StockMarket;
GO

DROP TABLE IF EXISTS ShareInTransaction, StockTransaction, SaleOrder, BuyOrder,
                     Share, Broker, StockExchangeParticipant, Company;
GO

CREATE TABLE StockExchangeParticipant
(
    id                  INT PRIMARY KEY,
    join_date           DATE,
    status              VARCHAR(32),
    address             VARCHAR(256),
    bank_account_number VARCHAR(32),
    name                VARCHAR(256),
    surname             VARCHAR(256)
);

CREATE TABLE Company
(
    id        INT PRIMARY KEY,
    shortcut  VARCHAR(10) NOT NULL UNIQUE,
    join_date DATE,
    status    VARCHAR(32),
    segment   VARCHAR(64)
);

-- A block of shares of one company held by one participant.
CREATE TABLE Share
(
    id             INT PRIMARY KEY,
    company_id     INT NOT NULL REFERENCES Company,
    participant_id INT NOT NULL REFERENCES StockExchangeParticipant
);

CREATE TABLE Broker
(
    id        INT PRIMARY KEY,
    join_date DATE,
    name      VARCHAR(256)
);

CREATE TABLE BuyOrder
(
    id                   INT PRIMARY KEY,
    amount_of_shares     INT NOT NULL,
    type                 VARCHAR(32),
    price                DECIMAL(10, 2),
    participant_id       INT NOT NULL REFERENCES StockExchangeParticipant,
    broker_id            INT NOT NULL REFERENCES Broker,
    date_of_placement    DATETIME2(0),
    date_of_finalization DATETIME2(0),
    status               VARCHAR(32),
    company_id           INT NOT NULL REFERENCES Company
);

CREATE TABLE SaleOrder
(
    id                   INT PRIMARY KEY,
    amount_of_shares     INT NOT NULL,
    type                 VARCHAR(32),
    price                DECIMAL(10, 2),
    participant_id       INT NOT NULL REFERENCES StockExchangeParticipant,
    broker_id            INT NOT NULL REFERENCES Broker,
    date_of_placement    DATETIME2(0),
    date_of_finalization DATETIME2(0),
    status               VARCHAR(32),
    company_id           INT NOT NULL REFERENCES Company
);

-- One execution of a buy order against a sale order.
CREATE TABLE StockTransaction
(
    id               INT PRIMARY KEY,
    amount_of_shares INT NOT NULL,
    date_and_time    DATETIME2(0),
    price            DECIMAL(10, 2) NOT NULL,
    buy_id           INT NOT NULL REFERENCES BuyOrder,
    sale_id          INT NOT NULL REFERENCES SaleOrder
);

-- The block of shares a transaction was made on.
CREATE TABLE ShareInTransaction
(
    id             INT PRIMARY KEY,
    share_id       INT NOT NULL REFERENCES Share,
    transaction_id INT NOT NULL REFERENCES StockTransaction
);
GO
