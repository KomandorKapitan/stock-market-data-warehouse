"""Checks that the generated snapshots are consistent with the source schema.

Run with: python -m unittest discover generator
"""

import csv
import filecmp
import tempfile
import unittest
from collections import defaultdict
from pathlib import Path

from generate import HEADERS, generate

SNAPSHOTS = ("snapshot1", "snapshot2")


def read(directory, table):
    with open(directory / f"{table}.csv", newline="", encoding="utf-8") as file:
        return list(csv.DictReader(file))


class GeneratedDataTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.out = Path(cls.temp.name) / "data"
        cls.counts = generate(cls.out, seed=7, scale=0.05)
        cls.snapshots = {name: {table: read(cls.out / name, table) for table in HEADERS}
                         for name in SNAPSHOTS}
        # The database after both loads: later rows replace earlier ones with the same id.
        cls.db = {}
        for table in HEADERS:
            rows = {}
            for name in SNAPSHOTS:
                for row in cls.snapshots[name][table]:
                    rows[row["id"]] = row
            cls.db[table] = rows

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def test_files_have_headers_and_rows(self):
        for name in SNAPSHOTS:
            for table, header in HEADERS.items():
                with open(self.out / name / f"{table}.csv", newline="", encoding="utf-8") as file:
                    self.assertEqual(next(csv.reader(file)), header, f"{name}/{table}")
                self.assertGreater(self.counts[name][table], 0, f"{name}/{table}")
                self.assertEqual(self.counts[name][table], len(self.snapshots[name][table]))

    def test_ids_are_unique_within_a_snapshot(self):
        for name in SNAPSHOTS:
            for table, rows in self.snapshots[name].items():
                ids = [row["id"] for row in rows]
                self.assertEqual(len(ids), len(set(ids)), f"{name}/{table}")

    def test_inserted_rows_do_not_repeat_across_snapshots(self):
        for table in ("participant", "broker", "buy_order", "sale_order", "transaction",
                      "share_in_transaction"):
            first = {row["id"] for row in self.snapshots["snapshot1"][table]}
            second = {row["id"] for row in self.snapshots["snapshot2"][table]}
            self.assertFalse(first & second, table)

    def test_foreign_keys(self):
        db = self.db
        references = [
            ("share", "company_id", "company"),
            ("share", "participant_id", "participant"),
            ("buy_order", "participant_id", "participant"),
            ("buy_order", "broker_id", "broker"),
            ("buy_order", "company_id", "company"),
            ("sale_order", "participant_id", "participant"),
            ("sale_order", "broker_id", "broker"),
            ("sale_order", "company_id", "company"),
            ("transaction", "buy_id", "buy_order"),
            ("transaction", "sale_id", "sale_order"),
            ("share_in_transaction", "share_id", "share"),
            ("share_in_transaction", "transaction_id", "transaction"),
            ("broker_fees", "id", "broker"),
        ]
        for table, column, target in references:
            for row in db[table].values():
                self.assertIn(row[column], db[target], f"{table}.{column}")
        self.assertEqual(set(db["broker_fees"]), set(db["broker"]))

    def test_foreign_keys_hold_after_the_first_snapshot_alone(self):
        first = {table: {row["id"] for row in rows}
                 for table, rows in self.snapshots["snapshot1"].items()}
        for row in self.snapshots["snapshot1"]["transaction"]:
            self.assertIn(row["buy_id"], first["buy_order"])
            self.assertIn(row["sale_id"], first["sale_order"])
        for row in self.snapshots["snapshot1"]["share_in_transaction"]:
            self.assertIn(row["share_id"], first["share"])

    def test_company_shortcuts_are_unique(self):
        shortcuts = [row["shortcut"] for row in self.db["company"].values()]
        self.assertEqual(len(shortcuts), len(set(shortcuts)))

    def test_transactions_match_their_orders(self):
        db = self.db
        filled = defaultdict(int)
        last_fill = {}
        for transaction in db["transaction"].values():
            buy = db["buy_order"][transaction["buy_id"]]
            sale = db["sale_order"][transaction["sale_id"]]
            self.assertEqual(buy["company_id"], sale["company_id"])
            self.assertNotEqual(buy["participant_id"], sale["participant_id"])
            self.assertGreater(transaction["date_and_time"], buy["date_of_placement"])
            self.assertGreater(transaction["date_and_time"], sale["date_of_placement"])
            self.assertGreater(int(transaction["amount_of_shares"]), 0)
            for side, order in (("buy", buy), ("sale", sale)):
                key = (side, order["id"])
                filled[key] += int(transaction["amount_of_shares"])
                last_fill[key] = max(last_fill.get(key, ""), transaction["date_and_time"])
        for side in ("buy", "sale"):
            for order in db[f"{side}_order"].values():
                key = (side, order["id"])
                amount = int(order["amount_of_shares"])
                if order["status"] == "finalized":
                    self.assertEqual(filled[key], amount)
                    self.assertEqual(order["date_of_finalization"], last_fill[key])
                else:
                    self.assertLess(filled[key], amount)
                    self.assertEqual(order["date_of_finalization"], "")
                if order["status"] == "suspended":
                    self.assertEqual(filled[key], 0)

    def test_each_transaction_moves_one_block_of_the_traded_company(self):
        db = self.db
        linked = defaultdict(list)
        for link in db["share_in_transaction"].values():
            linked[link["transaction_id"]].append(link["share_id"])
        for transaction in db["transaction"].values():
            self.assertEqual(len(linked[transaction["id"]]), 1)
            share = db["share"][linked[transaction["id"]][0]]
            sale = db["sale_order"][transaction["sale_id"]]
            self.assertEqual(share["company_id"], sale["company_id"])

    def test_orders_are_placed_after_the_company_debut_on_working_days(self):
        import datetime as dt
        for side in ("buy", "sale"):
            for order in self.db[f"{side}_order"].values():
                company = self.db["company"][order["company_id"]]
                self.assertGreaterEqual(order["date_of_placement"][:10], company["join_date"])
                placed = dt.datetime.fromisoformat(order["date_of_placement"])
                self.assertLess(placed.weekday(), 5)
                self.assertTrue(7 <= placed.hour < 17)

    def test_transactions_are_numbered_in_time_order_within_the_periods(self):
        periods = {"snapshot1": ("2016-01-01", "2017-01-01"), "snapshot2": ("2017-01-01", "2017-02-01")}
        previous_id = 0
        for name in SNAPSHOTS:
            previous_time = ""
            for row in self.snapshots[name]["transaction"]:
                self.assertGreater(int(row["id"]), previous_id)
                self.assertGreaterEqual(row["date_and_time"], previous_time)
                self.assertTrue(periods[name][0] <= row["date_and_time"] < periods[name][1])
                self.assertTrue("07:00:00" <= row["date_and_time"][11:] < "17:00:00")
                previous_id, previous_time = int(row["id"]), row["date_and_time"]

    def test_second_snapshot_changes_existing_rows(self):
        first, second = self.snapshots["snapshot1"], self.snapshots["snapshot2"]
        old_companies = {row["id"]: row for row in first["company"]}
        changed = [row for row in second["company"] if row["id"] in old_companies]
        self.assertTrue(changed)
        for row in changed:
            self.assertNotEqual(row["segment"], old_companies[row["id"]]["segment"])
            self.assertEqual(row["shortcut"], old_companies[row["id"]]["shortcut"])
        self.assertTrue([row for row in second["company"] if row["id"] not in old_companies])

        old_shares = {row["id"]: row for row in first["share"]}
        moved = [row for row in second["share"] if row["id"] in old_shares]
        self.assertTrue(moved)
        for row in moved:
            self.assertEqual(row["company_id"], old_shares[row["id"]]["company_id"])

        old_fees = {row["id"]: row["provision"] for row in first["broker_fees"]}
        self.assertTrue([row for row in second["broker_fees"]
                         if row["id"] in old_fees and row["provision"] != old_fees[row["id"]]])

    def test_same_seed_gives_the_same_files(self):
        again = Path(self.temp.name) / "again"
        generate(again, seed=7, scale=0.05)
        for name in SNAPSHOTS:
            files = [f"{table}.csv" for table in HEADERS]
            _, mismatch, errors = filecmp.cmpfiles(self.out / name, again / name, files, shallow=False)
            self.assertEqual((mismatch, errors), ([], []))


if __name__ == "__main__":
    unittest.main()
