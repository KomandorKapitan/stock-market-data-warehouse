-- Runs the whole ETL: the dimensions first, then the facts.
--
-- Run it with sqlcmd from the root of the repository, after every load of the
-- source database:
--
--   sqlcmd -S <server> -E -b -v SnapshotDir="<directory of the loaded snapshot>" -i sql\etl\run_etl.sql

:r sql\etl\01_junk_and_time.sql
:r sql\etl\02_date.sql
:r sql\etl\03_broker.sql
:r sql\etl\04_company.sql
:r sql\etl\05_transaction_fact.sql
