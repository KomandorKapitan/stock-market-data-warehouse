# Stock market data warehouse

A data warehouse for a stock exchange, from the operational database to the
report:

```
generator ──> StockMarket ──> ETL ──> StockMarketDW ──> OLAP cube ──> Power BI report
 (Python)     (source DB)   (T-SQL)   (star schema)      (SSAS)
```

The warehouse answers questions about turnover, volume and brokerage cost:
how they depend on the company's segment, the broker's provision level, the
time of day, holidays and company debuts.

## Contents

| Path | What it is |
|---|---|
| `generator/` | Python generator of synthetic source data, with tests |
| `sql/source/` | The source database: schema and CSV loader |
| `sql/warehouse/` | The warehouse: star schema and holiday calendar |
| `sql/etl/` | ETL scripts that fill the dimensions and the fact table |
| `sql/tests/` | Checks and scenarios for the ETL |
| `cube/` | Analysis Services multidimensional project built on the warehouse |
| `report/` | Power BI report (`.pbix`) and its PDF export |

## Source database

`StockMarket` is the exchange's operational system.

| Table | Content |
|---|---|
| `StockExchangeParticipant` | investors |
| `Company` | listed companies: ticker (`shortcut`), debut date, segment |
| `Broker` | brokers |
| `Share` | a block of shares of one company held by one participant |
| `BuyOrder`, `SaleOrder` | orders placed by participants through brokers |
| `StockTransaction` | one execution of a buy order against a sale order |
| `ShareInTransaction` | the block of shares a transaction was made on |

The brokers' provision levels are not in the database. They come from a
separate file, `broker_fees.csv`, which the ETL joins with the brokers.

## Generator

`generator/generate.py` writes two snapshots of CSV files:

- `snapshot1` — the exchange at the end of 2016;
- `snapshot2` — what January 2017 added and changed: new participants,
  brokers, companies, orders and transactions, companies that moved to another
  segment, blocks of shares that changed owner, brokers with a new provision.

Orders are placed on working days between 07:00 and 17:00, after the company's
debut. A transaction matches a buy order and a sale order of the same company
placed around the same time, and an order can be filled by several
transactions. A few companies attract most of the orders, so companies differ
in the number of transactions. The same seed always gives the same files.

```sh
pip install -r generator/requirements.txt
python generator/generate.py --out data --seed 2016 --scale 1.0
```

`--scale` multiplies the size of the data set; `1.0` gives about 65,000
transactions. Requires Python 3.10 or newer.

The tests generate a small data set and check it against the rules of the
source schema: foreign keys, order amounts, dates, and what the second
snapshot changes.

```sh
python -m unittest discover generator
```

## Warehouse

`StockMarketDW` is a star schema.

| Table | Role | Content |
|---|---|---|
| `Transaction_` | fact | one row for each side of a transaction (buy and sell): `turnover`, `cost` (the broker's provision), `volume` |
| `Company` | dimension, SCD type 2 | ticker, segment, transaction number category (`few`, `some`, `normal`, `a lot`), validity period, `is_Current` |
| `Broker` | dimension, SCD type 1 | provision level category (`small`, `normal`, `big`) |
| `Date` | dimension | day, month, year, day of week, flags for the day and the week before a holiday |
| `Time` | dimension | time of day: `MORNING` (before 08:00), `NOON` (08:00–12:00), `AFTERNOON` |
| `Junk` | junk dimension | whether a company has its debut on the day of the transaction or on the next day |

Every dimension has a row with the key `-1` for unknown values, so a
transaction with a missing attribute is still loaded.

## ETL

`sql/etl/run_etl.sql` runs the scripts in order. The ETL is incremental: it
can be run after every load of the source database.

1. `01_junk_and_time.sql` — adds the fixed rows of `Junk` and `Time`.
2. `02_date.sql` — adds the days between the first and the last transaction
   and marks them with the holiday calendar.
3. `03_broker.sql` — stages `broker_fees.csv` and adds or updates the brokers.
4. `04_company.sql` — counts each company's transactions in the latest month
   of the data. When the category or the segment of a company changes, its
   current row is closed and a new one is added.
5. `05_transaction_fact.sql` — loads the transactions that are not in the
   warehouse yet. A fact gets the dimension rows that are current at load
   time, so facts loaded before a company changed keep its earlier
   description.

## Running

Requires SQL Server 2017 or newer and `sqlcmd`. Run the commands from the root
of the repository. `SnapshotDir` is read by the SQL Server service, so it has
to be a path the service can access.

```powershell
# create both databases
sqlcmd -S localhost -E -b -i sql\source\01_create_source_db.sql
sqlcmd -S localhost -E -b -i sql\warehouse\01_create_warehouse.sql
sqlcmd -S localhost -E -b -i sql\warehouse\02_holiday_calendar.sql

# first snapshot: load the source, then run the ETL
sqlcmd -S localhost -E -b -v SnapshotDir="C:\path\to\data\snapshot1" -i sql\source\02_load_snapshot.sql
sqlcmd -S localhost -E -b -v SnapshotDir="C:\path\to\data\snapshot1" -i sql\etl\run_etl.sql

# second snapshot: the same two steps
sqlcmd -S localhost -E -b -v SnapshotDir="C:\path\to\data\snapshot2" -i sql\source\02_load_snapshot.sql
sqlcmd -S localhost -E -b -v SnapshotDir="C:\path\to\data\snapshot2" -i sql\etl\run_etl.sql
```

After the second run the `Company` dimension holds closed rows next to the
current ones: for the companies that changed segment, and for those whose
number of transactions in January fell into another category.

## ETL tests

Each script prints `PASSED` for every check and raises an error otherwise.

```powershell
sqlcmd -S localhost -E -b -i sql\tests\01_reconciliation.sql
sqlcmd -S localhost -E -b -v SnapshotDir="C:\path\to\data\snapshot2" -i sql\tests\02_company_segment_change.sql
sqlcmd -S localhost -E -b -v SnapshotDir="C:\path\to\data\snapshot2" -i sql\tests\03_unknown_transaction_date.sql
```

- `01_reconciliation.sql` compares the warehouse with the source: number of
  facts, volume, turnover, dimension rows. It changes nothing.
- `02_company_segment_change.sql` moves a company to another segment, adds a
  transaction for it, reruns the ETL and checks the type 2 change.
- `03_unknown_transaction_date.sql` adds a transaction without a date, reruns
  the ETL and checks that its facts use the unknown members.

The two scenarios change the source database. To start over, run the scripts
from the "Running" section again.

## Cube and report

`cube/StockMarket.sln` is an Analysis Services multidimensional project
(Visual Studio with the Analysis Services projects extension). Its data source
points at `StockMarketDW` on `localhost`. The cube `Stock Market DW` has the
measures turnover, cost, volume and transaction count, their averages, and two
KPIs that compare turnover and the number of transactions with the previous
period.

`report/DW_report.pbix` is a Power BI report with a live connection to the
cube; set the server in Power BI's data source settings to the instance the
cube is deployed on. `report/DW_report.pdf` is the report exported to PDF. Its
pages show:

- monthly average turnover per segment and each segment's share of the market;
- average monthly volume by the brokers' provision level, and the top five
  brokers of each month;
- monthly cost of transactions by time of day;
- weekly turnover by day of week and time of day;
- the number of transactions one day and one week before a holiday;
- average volume on a debut day and on the day before one;
- the two KPIs.
