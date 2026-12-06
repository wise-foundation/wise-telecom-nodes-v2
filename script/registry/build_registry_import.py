#!/usr/bin/env python3
"""Builds config/registry-import.<network>.json for MigrateReferralRegistry.

The list holds every address that appears as an indexed topic in the event log of the
chain's live registry (config/registry.<network>.json) from the registry's deploy block
up to the block the scan ends at. Every record the registry holds was written with an
event that names the user, so the list covers every user with a referrer, a sync key, a
payout designation or a flip marker. Addresses that hold no record (vaults, referrers)
are listed too; importing them changes nothing.

Once the successor is deployed (config/registry-successor.<network>.json), a payout event
(PayoutAddressSet, PayoutPushed) in a block after the successor's deploy block adds no
address to the list. The payout lane of the live registry stays open to any address, also
after the swap, so without this bound anyone could lengthen the list, and with it the
import, while the vaults wait between swap() and finish(). An address that any other event
names, or that a payout event named up to that block, stays on the list with its current
designation. An owner who designates for the first time after that block sets the
designation again on the successor once the migration has finished.

A second run continues from the stored toBlock and only adds addresses. The stored toBlock
is the head of the log source minus CONFIRMATIONS blocks (about ten minutes of the chain):
a log source can serve the newest blocks late, so the next run reads them again. --full
ignores the stored list and scans from the registry's deploy block; the migration's
finish() uses it, so the copy it closes does not rest on any earlier scan.

Log sources, in this order:
  --rpc-url URL   an RPC that serves eth_getLogs over --chunk blocks (default 10000)
  PUBLIC_SOURCE   the public endpoint recorded below for the network (base, robinhood)
  ETHERSCAN_KEY   the Etherscan v2 logs route (mainnet, arbitrum)
An RPC plan that caps eth_getLogs at a few blocks cannot serve the scan; base and robinhood
need an endpoint that answers a range of 10000 blocks or more.

MigrateReferralRegistry runs this file itself, with the network alone, before every phase
that reads the list, so the list is never older than the run.

Usage:
  python3 script/registry/build_registry_import.py <network> [--rpc-url URL] [--chunk N] [--full]
The script prints counts only, never a url or a key.
"""
import argparse
import glob
import json
import os
import sys
import time
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CHAIN_ID = {"mainnet": 1, "base": 8453, "arbitrum": 42161, "robinhood": 4663}
CONFIRMATIONS = {"mainnet": 64, "base": 300, "arbitrum": 2400, "robinhood": 5000}
PUBLIC_SOURCE = {
    "base": ("https://base.gateway.tenderly.co", 1000),
    "robinhood": ("https://rpc.mainnet.chain.robinhood.com", 100000),
}
PAYOUT_TOPICS = {
    "0xad91906dafae7eb9944e6a7fd6d4d13378fc73cae9373ef8e4e37bd2db77e087",
    "0x9e32d1122deb3df349e318c1e00ca87a15aa2c1b5e2f63578d6d802a4fbdfd4e",
}


def fetch_json(url, body=None):
    last = None
    for attempt in range(12):
        try:
            req = urllib.request.Request(
                url, body, {"Content-Type": "application/json", "User-Agent": "curl/8"}
            )
            return json.load(urllib.request.urlopen(req, timeout=60))
        except Exception as exc:
            last = exc
            time.sleep(2 * (attempt + 1))
    raise RuntimeError("log source failed: " + type(last).__name__)


def deploy_block(net, registry, script="DeployReferralRegistry.s.sol"):
    base = os.path.join(ROOT, "broadcast", script, str(CHAIN_ID[net]))
    for path in sorted(glob.glob(os.path.join(base, "*.json"))):
        for receipt in json.load(open(path)).get("receipts", []):
            created = (receipt.get("contractAddress") or "").lower()
            if created == registry.lower():
                return int(receipt["blockNumber"], 16)
    raise RuntimeError("no broadcast receipt creates the recorded registry")


def payout_cutoff(net):
    path = os.path.join(ROOT, "config", "registry-successor.%s.json" % net)
    if not os.path.exists(path):
        return None
    return deploy_block(net, json.load(open(path))["registry"], "MigrateReferralRegistry.s.sol")


def scan_rpc(url, registry, start, chunk):
    def rpc(method, params):
        body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params})
        answer = fetch_json(url, body.encode())
        if "result" not in answer:
            raise RuntimeError("rpc error")
        return answer["result"]

    head = int(rpc("eth_blockNumber", []), 16)

    def one(lo):
        hi = min(lo + chunk - 1, head)
        return rpc(
            "eth_getLogs",
            [{"address": registry, "fromBlock": hex(lo), "toBlock": hex(hi)}],
        )

    with ThreadPoolExecutor(max_workers=8) as pool:
        parts = list(pool.map(one, range(start, head + 1, chunk)))
    return [log for part in parts for log in part], head


def scan_etherscan(net, registry, start):
    key = os.environ["ETHERSCAN_KEY"]
    base = "https://api.etherscan.io/v2/api?"
    head = int(
        fetch_json(
            base
            + urllib.parse.urlencode(
                {"chainid": CHAIN_ID[net], "module": "proxy", "action": "eth_blockNumber", "apikey": key}
            )
        )["result"],
        16,
    )
    logs, seen, lo, page = [], set(), start, 1
    while True:
        query = {
            "chainid": CHAIN_ID[net],
            "module": "logs",
            "action": "getLogs",
            "address": registry,
            "fromBlock": lo,
            "toBlock": head,
            "page": page,
            "offset": 1000,
            "apikey": key,
        }
        answer = fetch_json(base + urllib.parse.urlencode(query))
        if answer.get("status") != "1":
            if "No records" in str(answer.get("message")):
                break
            raise RuntimeError("explorer error: " + str(answer.get("message"))[:60])
        for log in answer["result"]:
            mark = (log["transactionHash"], log["logIndex"])
            if mark not in seen:
                seen.add(mark)
                logs.append(log)
        if len(answer["result"]) < 1000:
            break
        last = int(answer["result"][-1]["blockNumber"], 16)
        if last == lo:
            page += 1
        else:
            lo, page = last, 1
    return logs, head


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("network", choices=sorted(CHAIN_ID))
    parser.add_argument("--rpc-url")
    parser.add_argument("--chunk", type=int)
    parser.add_argument("--full", action="store_true")
    args = parser.parse_args()

    public_url, public_chunk = PUBLIC_SOURCE.get(args.network, (None, 10000))
    rpc_url = args.rpc_url or public_url
    chunk = args.chunk or public_chunk

    registry = json.load(open(os.path.join(ROOT, "config", "registry.%s.json" % args.network)))["registry"]
    out_path = os.path.join(ROOT, "config", "registry-import.%s.json" % args.network)

    users = set()
    first = deploy_block(args.network, registry)
    start = first
    if os.path.exists(out_path) and not args.full:
        old = json.load(open(out_path))
        if old.get("registry", "").lower() == registry.lower() and "toBlock" in old:
            users = set(a.lower() for a in old["users"])
            start = old["toBlock"] + 1

    if rpc_url:
        logs, head = scan_rpc(rpc_url, registry, start, chunk)
    else:
        logs, head = scan_etherscan(args.network, registry, start)

    cutoff = payout_cutoff(args.network)

    for log in logs:
        if (
            cutoff is not None
            and log["topics"][0].lower() in PAYOUT_TOPICS
            and int(log["blockNumber"], 16) > cutoff
        ):
            continue
        for topic in log["topics"][1:]:
            if topic.startswith("0x000000000000000000000000"):
                users.add("0x" + topic[26:].lower())

    end = max(head - CONFIRMATIONS[args.network], start - 1)

    json.dump(
        {"registry": registry, "fromBlock": first, "toBlock": end, "users": sorted(users)},
        open(out_path, "w"),
        indent=2,
    )
    print(args.network, "blocks", start, "to", head, "list ends", end, "new logs", len(logs), "addresses", len(users))


if __name__ == "__main__":
    try:
        main()
    except RuntimeError as exc:
        print("FAILED:", exc)
        sys.exit(1)
