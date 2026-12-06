"""Synthetic data generator for the stock market source database.

Writes two snapshots of CSV files, one directory each:

    snapshot1   the state of the exchange at the end of 2016
    snapshot2   everything that was added or changed in January 2017

Every file has a header row. A snapshot holds the rows that are new or changed
since the previous one, so loading the snapshots in order reproduces the
history of the source database.

Usage: python generate.py [--out DIR] [--seed N] [--scale X]
"""

from __future__ import annotations

import argparse
import bisect
import csv
import datetime as dt
import random
from collections import defaultdict
from dataclasses import dataclass
from pathlib import Path

from faker import Faker

SEGMENTS = ["Finance", "Trade&Services", "Energy", "Technology", "Healthcare"]

# The trading session lasts from 07:00 to 17:00 on working days.
SESSION_OPEN = dt.time(7, 0)
SESSION_SECONDS = 10 * 3600

HEADERS = {
    "participant": ["id", "join_date", "status", "address", "bank_account_number", "name", "surname"],
    "company": ["id", "shortcut", "join_date", "status", "segment"],
    "broker": ["id", "join_date", "name"],
    "broker_fees": ["id", "name", "address", "contact", "provision"],
    "share": ["id", "company_id", "participant_id"],
    "buy_order": ["id", "amount_of_shares", "type", "price", "participant_id", "broker_id",
                  "date_of_placement", "date_of_finalization", "status", "company_id"],
    "sale_order": ["id", "amount_of_shares", "type", "price", "participant_id", "broker_id",
                   "date_of_placement", "date_of_finalization", "status", "company_id"],
    "transaction": ["id", "amount_of_shares", "date_and_time", "price", "buy_id", "sale_id"],
    "share_in_transaction": ["id", "share_id", "transaction_id"],
}


@dataclass
class Company:
    id: int
    shortcut: str
    join_date: dt.date
    status: str
    segment: str
    base_price: int  # in cents
    weight: float    # share of the market's orders

    def row(self):
        return [self.id, self.shortcut, self.join_date.isoformat(), self.status, self.segment]


@dataclass
class Broker:
    id: int
    join_date: dt.date
    name: str
    address: str
    contact: str
    provision: float

    def row(self):
        return [self.id, self.join_date.isoformat(), self.name]

    def fee_row(self):
        return [self.id, self.name, self.address, self.contact, f"{self.provision:.2f}"]


@dataclass
class Order:
    side: str
    amount: int
    type: str
    price: int  # in cents
    participant_id: int
    broker_id: int
    company_id: int
    day: int  # index of the trading day the order was placed on
    placed: dt.datetime
    share_id: int | None  # the block of shares offered by a sale order
    remaining: int
    id: int = 0
    last_fill: dt.datetime | None = None
    status: str = "active"

    def row(self):
        finalized = timestamp(self.last_fill) if self.status == "finalized" else ""
        return [self.id, self.amount, self.type, money(self.price), self.participant_id,
                self.broker_id, timestamp(self.placed), finalized, self.status, self.company_id]


def money(cents):
    return f"{cents // 100}.{cents % 100:02d}"


def timestamp(moment):
    return moment.strftime("%Y-%m-%dT%H:%M:%S")


def trading_days(first, last):
    days = []
    day = first
    while day <= last:
        if day.weekday() < 5:
            days.append(day)
        day += dt.timedelta(days=1)
    return days


class Market:
    """The state of the exchange, carried from one snapshot to the next."""

    def __init__(self, seed):
        self.rng = random.Random(seed)
        self.fake = Faker("en_US")
        self.fake.seed_instance(seed)
        self.participants = []            # ids
        self.companies = {}               # id -> Company
        self.brokers = {}                 # id -> Broker
        self.shares = {}                  # id -> [company id, owner's participant id]
        self.shares_by_company = defaultdict(list)
        self.shortcuts = set()
        self.last_id = defaultdict(int)

    def new_id(self, table):
        self.last_id[table] += 1
        return self.last_id[table]

    def random_date(self, first, last):
        return first + dt.timedelta(days=self.rng.randint(0, (last - first).days))

    def add_participants(self, count, joined_from, joined_to):
        rows = []
        for _ in range(count):
            participant_id = self.new_id("participant")
            self.participants.append(participant_id)
            rows.append([
                participant_id,
                self.random_date(joined_from, joined_to).isoformat(),
                "suspended" if self.rng.random() < 0.05 else "active",
                self.fake.address().replace("\n", ", "),
                "".join(self.rng.choice("0123456789") for _ in range(26)),
                self.fake.first_name(),
                self.fake.last_name(),
            ])
        return rows

    def add_brokers(self, count, joined_from, joined_to):
        added = []
        for _ in range(count):
            broker = Broker(
                id=self.new_id("broker"),
                join_date=self.random_date(joined_from, joined_to),
                name=self.fake.company(),
                address=self.fake.address().replace("\n", ", "),
                contact=self.fake.company_email(),
                provision=self.rng.randint(1, 60) / 100,
            )
            self.brokers[broker.id] = broker
            added.append(broker)
        return [broker.row() for broker in added]

    def change_provisions(self, count):
        for broker_id in self.rng.sample(sorted(self.brokers), min(count, len(self.brokers))):
            broker = self.brokers[broker_id]
            broker.provision = self.rng.choice(
                [p / 100 for p in range(1, 61) if p / 100 != broker.provision])

    def fee_rows(self):
        return [self.brokers[broker_id].fee_row() for broker_id in sorted(self.brokers)]

    def new_shortcut(self):
        while True:
            letters = self.rng.randint(3, 4)
            shortcut = "".join(self.rng.choice("ABCDEFGHIJKLMNOPQRSTUVWXYZ") for _ in range(letters))
            if shortcut not in self.shortcuts:
                self.shortcuts.add(shortcut)
                return shortcut

    def add_companies(self, join_dates):
        """Adds one company per join date. A few companies attract most of the
        orders: the weights fall with the company's popularity rank."""
        ranks = list(range(len(self.companies) + 1, len(self.companies) + len(join_dates) + 1))
        self.rng.shuffle(ranks)
        added = []
        for join_date, rank in zip(join_dates, ranks):
            company = Company(
                id=self.new_id("company"),
                shortcut=self.new_shortcut(),
                join_date=join_date,
                status="suspended" if self.rng.random() < 0.03 else "active",
                segment=self.rng.choice(SEGMENTS),
                base_price=self.rng.randint(500, 200000),
                weight=rank ** -1.1,
            )
            self.companies[company.id] = company
            added.append(company)
        return added

    def change_segments(self, count):
        changed = self.rng.sample(sorted(self.companies), min(count, len(self.companies)))
        for company_id in changed:
            company = self.companies[company_id]
            company.segment = self.rng.choice([s for s in SEGMENTS if s != company.segment])
        return changed

    def add_shares(self, count, companies):
        """Adds blocks of shares: one for each of the companies first, the rest
        spread at random."""
        added = []
        for i in range(max(count, len(companies))):
            company = companies[i] if i < len(companies) else self.rng.choice(companies)
            share_id = self.new_id("share")
            self.shares[share_id] = [company.id, self.rng.choice(self.participants)]
            self.shares_by_company[company.id].append(share_id)
            added.append(share_id)
        return added

    def share_rows(self, share_ids):
        return [[share_id, *self.shares[share_id]] for share_id in sorted(share_ids)]

    def place_orders(self, side, count, companies, weights, days):
        orders = []
        brokers = sorted(self.brokers)
        for company in self.rng.choices(companies, weights, k=count):
            first_day = bisect.bisect_left(days, company.join_date)
            day = self.rng.randint(first_day, len(days) - 1)
            # Leave the last two minutes of the session for the transactions.
            placed = (dt.datetime.combine(days[day], SESSION_OPEN)
                      + dt.timedelta(seconds=self.rng.randrange(SESSION_SECONDS - 120)))
            if side == "sale":
                share_id = self.rng.choice(self.shares_by_company[company.id])
                participant_id = self.shares[share_id][1]
            else:
                share_id = None
                participant_id = self.rng.choice(self.participants)
            amount = self.rng.randint(1, 250)
            orders.append(Order(
                side=side,
                amount=amount,
                type=self.rng.choice(["market", "limit"]),
                price=round(company.base_price * self.rng.uniform(0.95, 1.05)),
                participant_id=participant_id,
                broker_id=self.rng.choice(brokers),
                company_id=company.id,
                day=day,
                placed=placed,
                share_id=share_id,
                remaining=amount,
            ))
        orders.sort(key=lambda order: order.placed)
        for order in orders:
            order.id = self.new_id(side + "_order")
        return orders

    def trade(self, first_day, last_day, order_count, transaction_count):
        """Places orders in the period and matches them into transactions.

        Returns the buy orders, the sale orders, the transaction rows, the
        share-in-transaction rows and the ids of the blocks of shares that
        changed owner.
        """
        days = trading_days(first_day, last_day)
        companies = [company for company in self.companies.values()
                     if company.status == "active" and company.join_date <= days[-1]
                     and self.shares_by_company[company.id]]
        weights = [company.weight for company in companies]
        buy_orders = self.place_orders("buy", order_count, companies, weights, days)
        sale_orders = self.place_orders("sale", order_count, companies, weights, days)

        # Open orders of every company, in the order they were placed.
        open_buys = defaultdict(list)
        open_sales = defaultdict(list)
        for order in buy_orders:
            open_buys[order.company_id].append(order)
        for order in sale_orders:
            open_sales[order.company_id].append(order)

        fills = []  # (time, amount, price, buy order, sale order)
        for company in self.rng.choices(companies, weights, k=4 * transaction_count):
            if len(fills) == transaction_count:
                break
            buys, sales = open_buys[company.id], open_sales[company.id]
            if not buys or not sales:
                continue
            # Match a random buy order with a sale order placed around the same time.
            buy_index = self.rng.randrange(len(buys))
            buy = buys[buy_index]
            near = bisect.bisect_left(sales, buy.placed, key=lambda order: order.placed)
            sale_index = min(max(near + self.rng.randint(-3, 3), 0), len(sales) - 1)
            sale = sales[sale_index]
            if buy.participant_id == sale.participant_id:
                continue

            amount = self.rng.randint(1, min(buy.remaining, sale.remaining))
            placed = max(buy.placed, sale.placed)
            day = min(max(buy.day, sale.day) + self.rng.randint(0, 2), len(days) - 1)
            session_open = dt.datetime.combine(days[day], SESSION_OPEN)
            if days[day] == placed.date():
                left = SESSION_SECONDS - 1 - int((placed - session_open).total_seconds())
                moment = placed + dt.timedelta(seconds=self.rng.randint(1, left))
            else:
                moment = session_open + dt.timedelta(seconds=self.rng.randrange(SESSION_SECONDS))
            fills.append((moment, amount, (buy.price + sale.price) // 2, buy, sale))

            for order, orders, index in ((buy, buys, buy_index), (sale, sales, sale_index)):
                order.remaining -= amount
                order.last_fill = max(order.last_fill or moment, moment)
                if order.remaining == 0:
                    order.status = "finalized"
                    del orders[index]

        for order in buy_orders + sale_orders:
            if order.last_fill is None and self.rng.random() < 0.1:
                order.status = "suspended"

        fills.sort(key=lambda fill: fill[0])
        transactions, links, traded = [], [], set()
        for moment, amount, price, buy, sale in fills:
            transaction_id = self.new_id("transaction")
            transactions.append([transaction_id, amount, timestamp(moment), money(price), buy.id, sale.id])
            links.append([self.new_id("share_in_transaction"), sale.share_id, transaction_id])
            self.shares[sale.share_id][1] = buy.participant_id
            traded.add(sale.share_id)
        return buy_orders, sale_orders, transactions, links, traded


def write_csv(directory, table, rows):
    directory.mkdir(parents=True, exist_ok=True)
    with open(directory / f"{table}.csv", "w", newline="", encoding="utf-8") as file:
        writer = csv.writer(file)
        writer.writerow(HEADERS[table])
        writer.writerows(rows)
    return len(rows)


def generate(out, seed=2016, scale=1.0):
    """Writes both snapshots under `out` and returns the row counts per file."""

    def scaled(count, minimum=1):
        return max(minimum, round(count * scale))

    out = Path(out)
    market = Market(seed)
    rng = market.rng
    counts = {}

    # Snapshot 1: the exchange as of the end of 2016.
    year_start, year_end = dt.date(2016, 1, 1), dt.date(2016, 12, 31)
    founded_from, founded_to = dt.date(2005, 1, 1), dt.date(2015, 12, 31)
    participants = market.add_participants(scaled(2000, 10), founded_from, founded_to)
    brokers = market.add_brokers(scaled(40, 3), founded_from, founded_to)
    # Most companies were listed before 2016, the rest had their debut during the year.
    debut_days = trading_days(year_start, dt.date(2016, 11, 30))
    join_dates = [rng.choice(debut_days) if rng.random() < 0.3 else market.random_date(founded_from, founded_to)
                  for _ in range(scaled(100, 5))]
    companies = market.add_companies(join_dates)
    shares = market.add_shares(scaled(6000), companies)
    share_rows = market.share_rows(shares)
    buys, sales, transactions, links, traded = market.trade(
        year_start, year_end, scaled(20000, 50), scaled(60000, 100))

    snapshot = out / "snapshot1"
    counts["snapshot1"] = {
        "participant": write_csv(snapshot, "participant", participants),
        "company": write_csv(snapshot, "company", [company.row() for company in companies]),
        "broker": write_csv(snapshot, "broker", brokers),
        "broker_fees": write_csv(snapshot, "broker_fees", market.fee_rows()),
        "share": write_csv(snapshot, "share", share_rows),
        "buy_order": write_csv(snapshot, "buy_order", [order.row() for order in buys]),
        "sale_order": write_csv(snapshot, "sale_order", [order.row() for order in sales]),
        "transaction": write_csv(snapshot, "transaction", transactions),
        "share_in_transaction": write_csv(snapshot, "share_in_transaction", links),
    }

    # Snapshot 2: what January 2017 added and changed.
    month_start, month_end = dt.date(2017, 1, 1), dt.date(2017, 1, 31)
    changed_companies = market.change_segments(scaled(5))
    market.change_provisions(scaled(5))
    participants = market.add_participants(scaled(100, 2), month_start, month_end)
    brokers = market.add_brokers(scaled(3), month_start, month_end)
    debut_days = trading_days(month_start, dt.date(2017, 1, 20))
    new_companies = market.add_companies([rng.choice(debut_days) for _ in range(scaled(4))])
    new_shares = market.add_shares(scaled(200), new_companies)
    # Blocks of shares sold in 2016 now belong to their buyers.
    share_rows = market.share_rows(traded | set(new_shares))
    company_rows = [market.companies[company_id].row()
                    for company_id in sorted(changed_companies + [c.id for c in new_companies])]
    buys, sales, transactions, links, _ = market.trade(
        month_start, month_end, scaled(1700, 20), scaled(5000, 30))

    snapshot = out / "snapshot2"
    counts["snapshot2"] = {
        "participant": write_csv(snapshot, "participant", participants),
        "company": write_csv(snapshot, "company", company_rows),
        "broker": write_csv(snapshot, "broker", brokers),
        "broker_fees": write_csv(snapshot, "broker_fees", market.fee_rows()),
        "share": write_csv(snapshot, "share", share_rows),
        "buy_order": write_csv(snapshot, "buy_order", [order.row() for order in buys]),
        "sale_order": write_csv(snapshot, "sale_order", [order.row() for order in sales]),
        "transaction": write_csv(snapshot, "transaction", transactions),
        "share_in_transaction": write_csv(snapshot, "share_in_transaction", links),
    }
    return counts


def main():
    parser = argparse.ArgumentParser(description="Generate CSV snapshots of the stock market source database.")
    parser.add_argument("--out", default="data", help="output directory (default: data)")
    parser.add_argument("--seed", type=int, default=2016, help="random seed (default: 2016)")
    parser.add_argument("--scale", type=float, default=1.0,
                        help="size multiplier; 1.0 gives about 65,000 transactions (default: 1.0)")
    args = parser.parse_args()
    if args.scale <= 0:
        parser.error("--scale must be positive")

    for snapshot, tables in generate(args.out, args.seed, args.scale).items():
        print(snapshot)
        for table, rows in tables.items():
            print(f"  {table + '.csv':<26}{rows:>9}")


if __name__ == "__main__":
    main()
