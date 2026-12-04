#!/usr/bin/env python3
"""Make the gym's synthetic marketing data. Deterministic: the same files on every run.

A Brazilian online shop buys ads on Google, Meta and TikTok and sells online. Two extraction
batches play two mornings of a real ingestion job:
  batch_1  extracted Sat 2026-11-28 06:00 São Paulo: data from 2026-08-01 to 2026-11-27
  batch_2  extracted Mon 2026-11-30 06:00 São Paulo: 11-28 and 11-29, plus late rows and changes

Traps on purpose (and the lesson that finds each):
  D01  google_ads re-sent its 2026-10-12 file, so those rows arrive twice
  D01  orders are stamped in UTC; the business day is São Paulo time (UTC-3)
  D02  two QA test orders were made in production (utm_source 'qa')
  D03  meta_ads bills in USD, the others in BRL; no USD rate on weekends and holidays
  D03  tiktok_ads API outage 2026-09-10..12: the ads ran, the report never came (unknown, not zero)
  D04  campaign T02 moves from paid_social to paid_video, and M05's budget changes (batch_2)
  D05  batch_2 brings late orders (placed 11-25..27, synced on 11-29) and refunds of older orders
  D05  meta_ads restates its 2026-11-26 spend in batch_2
  S03  meta_ads API payloads as JSON lines (numbers as strings); batch_2 adds keys
  S04  batch_2's order changes as an AWS DMS-style CDC file (Op = I/U/D), with hard deletes
"""
from __future__ import annotations

import csv
import itertools
import json
import math
import random
from collections import Counter, defaultdict
from datetime import date, datetime, time, timedelta
from pathlib import Path

DATA = Path(__file__).resolve().parents[1] / "data"
rng = random.Random(20261128)

FIRST_DAY, B1_LAST, B2_LAST = date(2026, 8, 1), date(2026, 11, 27), date(2026, 11, 29)
FX_FIRST = date(2026, 7, 27)
B1_EXTRACT = datetime(2026, 11, 28, 9, 0)  # UTC: 06:00 in São Paulo
B2_EXTRACT = datetime(2026, 11, 30, 9, 0)
LOADED_AT = {1: "2026-11-28 09:15:00", 2: "2026-11-30 09:15:00"}
HOLIDAYS = {date(2026, 9, 7), date(2026, 10, 12), date(2026, 11, 2), date(2026, 11, 20)}
OUTAGE = {date(2026, 9, 10), date(2026, 9, 11), date(2026, 9, 12)}
RESENT_DAY, RESTATED_DAY = date(2026, 10, 12), date(2026, 11, 26)
PROMO = (date(2026, 11, 20), date(2026, 11, 29))  # Black Friday: 2026-11-27
UTC_OFFSET = timedelta(hours=3)  # São Paulo: UTC-3 all year since 2019

CURRENCY = {"google_ads": "BRL", "meta_ads": "USD", "tiktok_ads": "BRL"}
CPM = {"google_ads": 22.0, "meta_ads": 5.5, "tiktok_ads": 14.0}
UTM = {"google_ads": "google", "meta_ads": "meta", "tiktok_ads": "tiktok"}

# id, platform, name, channel, objective, daily budget (account currency), owner, first day, updated_at (UTC)
CAMPAIGNS = [
    ("G01", "google_ads", "Search - Brand", "paid_search", "conversions", 250, "ana", date(2026, 8, 1), "2026-07-20 13:00:00"),
    ("G02", "google_ads", "Search - Generic", "paid_search", "conversions", 800, "ana", date(2026, 8, 1), "2026-07-20 13:00:00"),
    ("G03", "google_ads", "Shopping - All Products", "paid_search", "conversions", 650, "bruno", date(2026, 8, 1), "2026-10-01 14:30:00"),
    ("G04", "google_ads", "YouTube - Awareness", "paid_video", "awareness", 400, "bruno", date(2026, 8, 1), "2026-07-20 13:00:00"),
    ("M01", "meta_ads", "Prospecting - Lookalike", "paid_social", "conversions", 110, "carla", date(2026, 8, 1), "2026-07-22 10:00:00"),
    ("M02", "meta_ads", "Retargeting - 30 days", "paid_social", "conversions", 70, "diego", date(2026, 8, 1), "2026-09-15 11:20:00"),
    ("M03", "meta_ads", "Catalog - Advantage+", "paid_social", "conversions", 90, "carla", date(2026, 8, 1), "2026-07-22 10:00:00"),
    ("M04", "meta_ads", "Reels - Awareness", "paid_social", "awareness", 50, "carla", date(2026, 8, 15), "2026-08-14 16:00:00"),
    ("M05", "meta_ads", "Black Friday - Promo", "paid_social", "conversions", 160, "diego", date(2026, 11, 1), "2026-10-30 09:00:00"),
    ("T01", "tiktok_ads", "Spark Ads - UGC", "paid_social", "conversions", 300, "elisa", date(2026, 8, 1), "2026-07-25 15:00:00"),
    ("T02", "tiktok_ads", "TopView - Launch", "paid_social", "awareness", 450, "elisa", date(2026, 9, 1), "2026-08-28 12:00:00"),
    ("T03", "tiktok_ads", "In-Feed - Black Friday", "paid_social", "conversions", 350, "elisa", date(2026, 11, 1), "2026-10-29 17:45:00"),
]
INFO = {c[0]: c for c in CAMPAIGNS}
# Changes made after the batch_1 extraction, so only batch_2 sees them.
B2_CHANGES = {
    "T02": {"channel": "paid_video", "updated_at": "2026-11-29 13:10:00"},
    "M05": {"daily_budget": 220, "updated_at": "2026-11-28 18:40:00"},
}

CAMPAIGN_FIELDS = ["campaign_id", "platform", "campaign_name", "channel", "objective", "daily_budget", "owner", "updated_at"]
SPEND_FIELDS = ["report_date", "platform", "campaign_id", "currency", "spend", "impressions", "clicks"]
FX_FIELDS = ["rate_date", "currency", "rate_to_brl"]
ORDER_FIELDS = ["order_id", "customer_id", "ordered_at", "status", "revenue_brl", "utm_source", "utm_campaign", "updated_at"]
CDC_FIELDS = ["Op", "commit_ts"] + ORDER_FIELDS
CUSTOMER_FIELDS = ["customer_id", "email", "phone", "state", "created_at"]
HOUR_WEIGHTS = [1.0, 0.7, 0.4, 0.2, 0.2, 0.2, 0.4, 0.8, 1.2, 1.6, 1.9, 2.0,
                2.0, 1.9, 1.8, 1.8, 1.9, 2.1, 2.4, 2.8, 3.2, 3.4, 3.1, 2.2]  # São Paulo hours


def days(first: date, last: date):
    d = first
    while d <= last:
        yield d
        d += timedelta(days=1)


def demand(d: date) -> float:
    return (0.85 if d.weekday() >= 5 else 1.0) * (1.8 if PROMO[0] <= d <= PROMO[1] else 1.0)


def fmt(moment: datetime) -> str:
    return moment.strftime("%Y-%m-%d %H:%M:%S")


def write_csv(path: Path, fields: list[str], rows: list[dict]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=fields, lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)


def campaign_rows(changes: dict) -> list[dict]:
    rows = []
    for cid, platform, name, channel, objective, budget, owner, _first, updated in CAMPAIGNS:
        row = {"campaign_id": cid, "platform": platform, "campaign_name": name, "channel": channel,
               "objective": objective, "daily_budget": budget, "owner": owner, "updated_at": updated}
        row.update(changes.get(cid, {}))
        rows.append(row)
    return rows


def make_spend() -> dict:
    spend = {}
    for d in days(FIRST_DAY, B2_LAST):
        for cid, platform, _name, channel, _obj, budget, _owner, first, _upd in CAMPAIGNS:
            if d < first:
                continue
            if d > B1_LAST and "daily_budget" in B2_CHANGES.get(cid, {}):
                budget = B2_CHANGES[cid]["daily_budget"]
            amount = round(budget * demand(d) * rng.uniform(0.72, 1.0), 2)
            impressions = int(amount / CPM[platform] * 1000 * rng.uniform(0.9, 1.1))
            ctr = 0.04 if channel == "paid_search" else 0.011
            spend[(d, cid)] = {
                "report_date": d.isoformat(), "platform": platform, "campaign_id": cid,
                "currency": CURRENCY[platform], "spend": f"{amount:.2f}", "impressions": impressions,
                "clicks": int(impressions * ctr * rng.uniform(0.8, 1.2)),
            }
    return spend


def reported(row: dict) -> bool:
    """The tiktok_ads API sent nothing during the outage, although the ads ran."""
    return not (row["platform"] == "tiktok_ads" and date.fromisoformat(row["report_date"]) in OUTAGE)


def make_fx() -> tuple[list[dict], dict]:
    rows, usd, rate = [], {}, 5.38
    for d in days(FX_FIRST, B1_LAST):
        if d.weekday() >= 5 or d in HOLIDAYS:
            continue
        rate = min(5.85, max(5.05, rate + rng.gauss(0, 0.03)))
        usd[d] = rate
        rows.append({"rate_date": d.isoformat(), "currency": "USD", "rate_to_brl": f"{rate:.4f}"})
    return rows, usd


def make_orders(spend: dict, usd: dict) -> tuple[list[dict], list[str]]:
    by_day = defaultdict(list)
    for (d, cid), row in sorted(spend.items()):
        by_day[d].append((cid, row))
    customers = [f"C{n:05d}" for n in range(1, 1801)]
    cum = list(itertools.accumulate(1 / (rank ** 0.5) for rank in range(1, 1801)))
    orders, seq = [], 0
    for d in days(FIRST_DAY, B2_LAST):
        rate = usd[max(k for k in usd if k <= d)]
        today = by_day[d]
        brl = [float(r["spend"]) * (rate if r["currency"] == "USD" else 1.0) for _, r in today]
        weights = [b * (1.4 if INFO[cid][4] == "conversions" else 0.4) for b, (cid, _) in zip(brl, today)]
        n_paid = int(sum(brl) / 105 * rng.uniform(0.85, 1.15))
        n_organic = int(30 * demand(d) * rng.uniform(0.8, 1.2))
        for i in range(n_paid + n_organic):
            seq += 1
            if i < n_paid:
                cid = rng.choices([c for c, _ in today], weights)[0]
                source, campaign = UTM[INFO[cid][1]], cid
            else:
                source, campaign = rng.choices(["organic", "email", "direct"], [5, 2, 3])[0], ""
            hour = rng.choices(range(24), HOUR_WEIGHTS)[0]
            ordered = datetime.combine(d, time(hour, rng.randrange(60), rng.randrange(60))) + UTC_OFFSET
            status = "cancelled" if rng.random() < 0.04 else "paid"
            first_at = ordered + timedelta(minutes=rng.randint(1, 20))
            if date(2026, 11, 25) <= d <= B1_LAST and rng.random() < 0.08:
                # Late: stuck in the payment gateway, synced to the shop database on 11-29.
                first_at = datetime(2026, 11, 29, 8, 0) + timedelta(minutes=rng.randint(0, 600))
            events = [(first_at, status)]
            if status == "paid" and rng.random() < 0.03:
                events.append((first_at + timedelta(days=rng.randint(2, 20), minutes=rng.randint(0, 600)), "refunded"))
            orders.append({
                "order_id": f"O{seq:06d}", "customer_id": rng.choices(customers, cum_weights=cum)[0],
                "ordered_at": fmt(ordered), "revenue_brl": f"{rng.lognormvariate(math.log(150), 0.55):.2f}",
                "utm_source": source, "utm_campaign": campaign, "events": events, "deleted_at": None,
            })
    # Two QA test orders made in production on 11-10, hard-deleted at the source on 11-29.
    for n in (1, 2):
        made = datetime(2026, 11, 10, 14, n)
        orders.append({"order_id": f"QA{n:04d}", "customer_id": "QA-TEST", "ordered_at": fmt(made),
                       "revenue_brl": "1.00", "utm_source": "qa", "utm_campaign": "",
                       "events": [(made + timedelta(minutes=1), "paid")], "deleted_at": datetime(2026, 11, 29, 20, 0)})
    # One refund reversed the same day: CDC sees both changes, the batch_2 extract only the final state.
    flip = next(o for o in orders if o["ordered_at"].startswith("2026-11-2") and len(o["events"]) == 1
                and o["events"][0][1] == "paid" and o["events"][0][0] < B1_EXTRACT)
    flip["events"] += [(datetime(2026, 11, 29, 10, 5), "refunded"), (datetime(2026, 11, 29, 15, 40), "paid")]
    return orders, customers


def state(order: dict, moment: datetime):
    if order["deleted_at"] and order["deleted_at"] <= moment:
        return None
    seen = [e for e in order["events"] if e[0] <= moment]
    return seen[-1] if seen else None


def order_row(order: dict, at: datetime, status: str) -> dict:
    return {"order_id": order["order_id"], "customer_id": order["customer_id"], "ordered_at": order["ordered_at"],
            "status": status, "revenue_brl": order["revenue_brl"], "utm_source": order["utm_source"],
            "utm_campaign": order["utm_campaign"], "updated_at": fmt(at)}


def insight_lines(rows: list[dict], purchases: Counter, drift: bool) -> str:
    lines = []
    for r in rows:
        bought = purchases[(date.fromisoformat(r["report_date"]), r["campaign_id"])]
        actions = [
            {"action_type": "link_click", "value": str(r["clicks"])},
            {"action_type": "add_to_cart", "value": str(int(r["clicks"] * 0.08))},
            {"action_type": "purchase", "value": bought if drift else str(bought)},
        ]
        payload = {"account_id": "act_1000001", "campaign_id": r["campaign_id"],
                   "campaign_name": INFO[r["campaign_id"]][2], "date_start": r["report_date"],
                   "date_stop": r["report_date"], "account_currency": "USD", "spend": r["spend"],
                   "impressions": str(r["impressions"]), "clicks": str(r["clicks"]), "actions": actions}
        if drift:  # batch_2: the API added a key and an action, and now sends purchase as a number
            payload["attribution_setting"] = "7d_click_1d_view"
            actions.append({"action_type": "omni_purchase", "value": bought})
        lines.append(json.dumps(payload, ensure_ascii=False))
    return "\n".join(lines) + "\n"


def main() -> None:
    spend = make_spend()
    fx_rows, usd = make_fx()
    orders, customers = make_orders(spend, usd)

    b1_orders = [order_row(o, *s) for o in orders if (s := state(o, B1_EXTRACT))]
    b2_orders, cdc = [], []
    for o in orders:
        changes = [e for e in o["events"] if B1_EXTRACT < e[0] <= B2_EXTRACT]
        if changes and (s := state(o, B2_EXTRACT)):
            b2_orders.append(order_row(o, *s))
        for at, status in changes:
            op = "I" if (at, status) == o["events"][0] else "U"
            cdc.append({"Op": op, "commit_ts": fmt(at)} | order_row(o, at, status))
        if o["deleted_at"] and B1_EXTRACT < o["deleted_at"] <= B2_EXTRACT:
            last_at, last_status = state(o, o["deleted_at"] - timedelta(seconds=1))
            cdc.append({"Op": "D", "commit_ts": fmt(o["deleted_at"])} | order_row(o, last_at, last_status))
    cdc.sort(key=lambda r: (r["commit_ts"], r["order_id"]))

    purchases = Counter()
    for o in orders:
        if o["utm_campaign"].startswith("M"):
            local_day = (datetime.strptime(o["ordered_at"], "%Y-%m-%d %H:%M:%S") - UTC_OFFSET).date()
            purchases[(local_day, o["utm_campaign"])] += 1

    states = ["SP", "RJ", "MG", "RS", "PR", "BA", "PE", "SC", "DF", "GO"]
    customer_rows = [
        {"customer_id": c, "email": f"{c.lower()}@example.com", "phone": f"+55 11 90000-{n:04d}",
         "state": rng.choices(states, [40, 14, 12, 7, 7, 6, 5, 5, 2, 2])[0],
         "created_at": fmt(datetime(2025, 1, 1) + timedelta(minutes=rng.randint(0, 800_000)))}
        for n, c in enumerate(customers, start=1)
    ]

    rows = sorted(spend.items())
    restated = [dict(r, spend=f"{float(r['spend']) * 0.93:.2f}")
                for (d, _), r in rows if d == RESTATED_DAY and r["platform"] == "meta_ads"]
    b1, b2 = DATA / "batch_1", DATA / "batch_2"

    write_csv(b1 / "campaigns.csv", CAMPAIGN_FIELDS, campaign_rows({}))
    write_csv(b1 / "ad_spend.csv", SPEND_FIELDS, [r for (d, _), r in rows if d <= B1_LAST and reported(r)])
    write_csv(b1 / f"ad_spend_resend_google_{RESENT_DAY}.csv", SPEND_FIELDS,
              [r for (d, _), r in rows if d == RESENT_DAY and r["platform"] == "google_ads"])
    write_csv(b1 / "orders.csv", ORDER_FIELDS, b1_orders)
    write_csv(b1 / "fx_rates.csv", FX_FIELDS, fx_rows)
    write_csv(b1 / "customers.csv", CUSTOMER_FIELDS, customer_rows)
    (b1 / "meta_insights.ndjson").write_text(insight_lines(
        [r for (d, _), r in rows if r["platform"] == "meta_ads" and date(2026, 11, 1) <= d <= B1_LAST],
        purchases, drift=False))

    write_csv(b2 / "campaigns.csv", CAMPAIGN_FIELDS, campaign_rows(B2_CHANGES))
    write_csv(b2 / "ad_spend.csv", SPEND_FIELDS, restated + [r for (d, _), r in rows if d > B1_LAST and reported(r)])
    write_csv(b2 / "orders.csv", ORDER_FIELDS, b2_orders)
    write_csv(b2 / "fx_rates.csv", FX_FIELDS, [])  # 11-28 and 11-29 are a weekend: no new rates
    write_csv(b2 / "orders_cdc_dms.csv", CDC_FIELDS, cdc)
    (b2 / "meta_insights.ndjson").write_text(insight_lines(
        restated + [r for (d, _), r in rows if r["platform"] == "meta_ads" and d > B1_LAST],
        purchases, drift=True))

    for n, folder in ((1, b1), (2, b2)):
        extracted = B1_EXTRACT if n == 1 else B2_EXTRACT
        (folder / "_batch.json").write_text(json.dumps(
            {"batch": n, "extracted_at_utc": fmt(extracted), "loaded_at": LOADED_AT[n]}, indent=2) + "\n")

    ops = Counter(r["Op"] for r in cdc)
    print(f"batch_1: {len(b1_orders)} orders, {sum(1 for (d, _), r in rows if d <= B1_LAST and reported(r))} spend rows, "
          f"{len(fx_rows)} FX rates, {len(customer_rows)} customers")
    print(f"batch_2: {len(b2_orders)} orders, CDC rows {dict(ops)}")


if __name__ == "__main__":
    main()
