// PayeeCheck relayer — minimal EIP-3009 relay for Aevum testnet.
// The payer signs a ReceiveWithAuthorization off-chain (in the web UI) and
// POSTs it here; the relayer submits payByNameWithAuthorization on-chain, so
// the payer needs no tQDAY gas.
//
// Rails (same pattern as the Aevum starter kit relayer):
//  - only calls payByNameWithAuthorization on the configured checkout
//  - the relayer CANNOT substitute a different payee: the signed EIP-3009
//    authorization uses nonce = authorizationNonce(from, payee, paymentId),
//    which commits to the resolved payee address. Swapping `name` changes
//    the nonce, so the token rejects the signature on-chain. (Audit fix A,
//    7 Des 2026 — the pre-fix nonce was bound only to paymentId, and a
//    malicious relayer COULD redirect the payment. See SECURITY.md.)
//  - per-IP rate limit (10 req/min) + daily relay cap via env, to stop draining
//    the relayer's tQDAY
//  - refuses to run on mainnet: chain id must be 44005 (Aevum testnet)
//
// Env: RPC_URL (default https://rpc-test.qday.info), CHECKOUT_ADDRESS,
//      RELAYER_PRIVATE_KEY (a dedicated TESTNET-ONLY wallet with a little
//      tQDAY — never a mainnet key), PORT (default 3000), DAILY_TX_CAP.
// Run: npm install && npm start
import http from "node:http";
import { ethers } from "ethers";

const RPC_URL = process.env.RPC_URL ?? "https://rpc-test.qday.info";
const CHECKOUT_ADDRESS = process.env.CHECKOUT_ADDRESS;
const RELAYER_PRIVATE_KEY = process.env.RELAYER_PRIVATE_KEY;
const PORT = Number(process.env.PORT ?? 3000);
const DAILY_TX_CAP = Number(process.env.DAILY_TX_CAP ?? 100);
const RATE_LIMIT_PER_MIN = 10;

if (!CHECKOUT_ADDRESS) {
  console.error("Missing CHECKOUT_ADDRESS env");
  process.exit(1);
}
if (!RELAYER_PRIVATE_KEY) {
  console.error("Missing RELAYER_PRIVATE_KEY env (testnet-only wallet)");
  process.exit(1);
}

const CHECKOUT_ABI = [
  "function payByNameWithAuthorization(string name,address from,uint256 amount,bytes32 paymentId,uint256 validAfter,uint256 validBefore,uint8 v,bytes32 r,bytes32 s)",
];

const provider = new ethers.JsonRpcProvider(RPC_URL);
const relayer = new ethers.Wallet(RELAYER_PRIVATE_KEY, provider);
const checkout = new ethers.Contract(CHECKOUT_ADDRESS, CHECKOUT_ABI, relayer);

const chainId = Number((await provider.getNetwork()).chainId);
if (chainId !== 44005) {
  console.error(`Refusing to run: chain id ${chainId} is not Aevum testnet (44005)`);
  process.exit(1);
}

// --- tiny in-memory guards (single-process demo relayer, not production) ---
const hitsPerIp = new Map(); // ip -> timestamps[]
let relayedToday = 0;
let todayKey = new Date().toISOString().slice(0, 10);

function rateLimited(ip) {
  const now = Date.now();
  const arr = (hitsPerIp.get(ip) ?? []).filter((t) => now - t < 60_000);
  arr.push(now);
  hitsPerIp.set(ip, arr);
  return arr.length > RATE_LIMIT_PER_MIN;
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    let data = "";
    req.on("data", (c) => (data += c));
    req.on("end", () => {
      try {
        resolve(JSON.parse(data || "{}"));
      } catch (e) {
        reject(e);
      }
    });
    req.on("error", reject);
  });
}

const server = http.createServer(async (req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Headers", "content-type");
  if (req.method === "OPTIONS") return res.writeHead(204).end();
  if (req.method !== "POST" || req.url !== "/relay") {
    res.writeHead(404, { "content-type": "application/json" });
    return res.end(JSON.stringify({ error: "POST /relay only" }));
  }
  const ip = req.socket.remoteAddress ?? "unknown";
  if (rateLimited(ip)) {
    res.writeHead(429, { "content-type": "application/json" });
    return res.end(JSON.stringify({ error: "rate limited, try again in a minute" }));
  }
  const day = new Date().toISOString().slice(0, 10);
  if (day !== todayKey) {
    todayKey = day;
    relayedToday = 0;
  }
  if (relayedToday >= DAILY_TX_CAP) {
    res.writeHead(429, { "content-type": "application/json" });
    return res.end(JSON.stringify({ error: "relayer daily cap reached" }));
  }
  let body;
  try {
    body = await readBody(req);
  } catch {
    res.writeHead(400, { "content-type": "application/json" });
    return res.end(JSON.stringify({ error: "invalid JSON" }));
  }
  const { name, from, amount, paymentId, validAfter, validBefore, v, r, s } = body;
  if (
    typeof name !== "string" ||
    !ethers.isAddress(from) ||
    amount === undefined ||
    !paymentId ||
    validAfter === undefined ||
    validBefore === undefined ||
    v === undefined ||
    !r ||
    !s
  ) {
    res.writeHead(400, { "content-type": "application/json" });
    return res.end(JSON.stringify({ error: "missing fields" }));
  }
  try {
    const tx = await checkout.payByNameWithAuthorization(
      name,
      from,
      amount,
      paymentId,
      validAfter,
      validBefore,
      v,
      r,
      s,
    );
    relayedToday += 1;
    res.writeHead(200, { "content-type": "application/json" });
    res.end(JSON.stringify({ txHash: tx.hash, relayedToday }));
  } catch (e) {
    res.writeHead(400, { "content-type": "application/json" });
    res.end(JSON.stringify({ error: String(e?.reason ?? e?.message ?? e) }));
  }
});

server.listen(PORT, () => {
  console.log(`PayeeCheck relayer on :${PORT} (chain 44005, relayer ${relayer.address})`);
});
