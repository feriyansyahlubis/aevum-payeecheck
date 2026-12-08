// PayeeCheck web UI — plain ethers v6, no build step.
// Reads config from window.PAYEECHECK_CONFIG (web/config.js).
// Notes on Aevum quirks handled here:
//  - HTTPS RPC only (no WebSocket): all reads are plain calls, events are
//    fetched with chunked getLogs (Aevum caps eth_getLogs at 1,000 blocks).
//  - Legacy transactions (type 0) for writes, like QDay's own faucet.
"use strict";

const CFG = window.PAYEECHECK_CONFIG;
const $ = (id) => document.getElementById(id);
const ZERO = "0x0000000000000000000000000000000000000000";

const REGISTRY_ABI = [
  "function resolve(string name) view returns (address payee, bool verified, bool exists)",
  "function suggest(string name) view returns (string[])",
  "function register(string name, address owner, bytes signature)",
  "function nonces(address owner) view returns (uint256)",
  "function ownerOf(string name) view returns (address)",
];
const CHECKOUT_ABI = [
  "function payByName(string name, uint256 amount, bytes32 paymentId)",
  "function payByNameWithAuthorization(string name, address from, uint256 amount, bytes32 paymentId, uint256 validAfter, uint256 validBefore, uint8 v, bytes32 r, bytes32 s)",
  "function authorizationNonce(address from, address payee, bytes32 paymentId) view returns (bytes32)",
  "function escrowIdFor(address payer, address payee, bytes32 paymentId) pure returns (bytes32)",
  "function escrows(bytes32 escrowId) view returns (address payer, address payee, uint256 amount, uint64 createdAt, uint64 day, uint8 status)",
  "function releaseEscrow(bytes32 escrowId)",
  "function refundEscrow(bytes32 escrowId)",
  "function maxPerTx() view returns (uint256)",
  "function dailyCap() view returns (uint256)",
  "event PaymentEscrowed(bytes32 indexed escrowId, bytes32 indexed paymentId, address indexed payer, address payee, uint256 amount)",
  "event PaymentSettled(bytes32 indexed paymentId, address indexed payer, address indexed payee, uint256 amount, bool gasless)",
];
const ERC20_ABI = [
  "function approve(address spender, uint256 amount) returns (bool)",
  "function allowance(address owner, address spender) view returns (uint256)",
  "function balanceOf(address) view returns (uint256)",
  "function decimals() view returns (uint8)",
];

let provider = null; // read-only, from CFG.rpcUrl
let signer = null;
let account = null;
let registry = null;
let checkout = null;
let token = null;

function log(msg) {
  const el = $("log");
  el.textContent += "\n" + msg;
  el.scrollTop = el.scrollHeight;
}
function esc(s) {
  return String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}
function txLink(hash) {
  return `<a href="${CFG.explorerUrl}/tx/${hash}" target="_blank" rel="noopener">${hash.slice(0, 18)}…</a>`;
}
function fmt(amount) {
  return (Number(amount) / 10 ** CFG.tusd8Decimals).toFixed(6).replace(/\.?0+$/, "");
}
function configured() {
  return CFG.registryAddress !== ZERO && CFG.checkoutAddress !== ZERO;
}

function initReadOnly() {
  provider = new ethers.JsonRpcProvider(CFG.rpcUrl, CFG.chainId, { staticNetwork: true });
  registry = new ethers.Contract(CFG.registryAddress, REGISTRY_ABI, provider);
  checkout = new ethers.Contract(CFG.checkoutAddress, CHECKOUT_ABI, provider);
  token = new ethers.Contract(CFG.tusd8Address, ERC20_ABI, provider);
  $("configLine").textContent =
    `Chain ${CFG.chainId} · tUSD8 ${CFG.tusd8Address.slice(0, 10)}… · ` +
    (configured()
      ? `registry ${CFG.registryAddress.slice(0, 10)}… · checkout ${CFG.checkoutAddress.slice(0, 10)}…`
      : "contracts not deployed yet — set addresses in web/config.js after deploy.");
}

async function connect() {
  if (!window.ethereum) {
    alert("No wallet found. Install MetaMask (or another injected wallet) and try again.");
    return;
  }
  const browserProvider = new ethers.BrowserProvider(window.ethereum);
  const net = await browserProvider.getNetwork();
  if (Number(net.chainId) !== CFG.chainId) {
    try {
      await window.ethereum.request({
        method: "wallet_switchEthereumChain",
        params: [{ chainId: "0x" + CFG.chainId.toString(16) }],
      });
    } catch (e) {
      await window.ethereum.request({
        method: "wallet_addEthereumChain",
        params: [{
          chainId: "0x" + CFG.chainId.toString(16),
          chainName: CFG.chainName,
          rpcUrls: [CFG.rpcUrl],
          blockExplorerUrls: [CFG.explorerUrl],
          nativeCurrency: { name: "tQDAY", symbol: "tQDAY", decimals: 18 },
        }],
      });
    }
  }
  signer = await browserProvider.getSigner();
  account = await signer.getAddress();
  $("accountLine").textContent = "Connected: " + account;
  log("Connected " + account);
  await refreshEscrows();
}

async function checkName() {
  const name = $("checkName").value.trim();
  if (!name) return;
  const out = $("checkResult");
  out.innerHTML = '<span class="muted">Checking…</span>';
  try {
    const [payee, verified, exists] = await registry.resolve(name);
    if (!exists) {
      const hints = await registry.suggest(name);
      out.innerHTML =
        `<span class="badge bad">NOT FOUND</span> <span class="muted">No payee is registered as “${esc(name)}”. Do not pay this name.</span>` +
        (hints.length
          ? `<br><span class="muted">Did you mean: ${hints.map((h) => `<b>${esc(h)}</b>`).join(", ")}?</span>`
          : "");
      log(`Check "${name}": NOT FOUND` + (hints.length ? ` (did you mean ${hints.join(", ")})` : ""));
    } else {
      // Payee info card (query-address-info principle, on Aevum): show who
      // this name resolves to + their tUSD8 balance before any payment.
      // A registered name with zero balance / no history deserves extra care.
      const balance = await token.balanceOf(payee);
      out.innerHTML =
        `<span class="badge ${verified ? "ok" : "warn"}">${verified ? "VERIFIED" : "REGISTERED — NOT VERIFIED"}</span><br>` +
        `<span class="muted">Address: <code>${payee}</code></span><br>` +
        `<span class="muted">tUSD8 balance: <b>${fmt(balance)}</b></span>` +
        (verified ? "" : `<br><span class="muted">First payment to this payee will be held in escrow until you release it.</span>`);
      log(`Check "${name}": ${payee} verified=${verified} balance=${fmt(balance)} tUSD8`);
    }
  } catch (e) {
    out.innerHTML = `<span class="badge bad">ERROR</span> <span class="muted">${esc(e?.message ?? e)}</span>`;
  }
}

async function registerName() {
  if (!signer) return alert("Connect your wallet first.");
  const name = $("regName").value.trim();
  if (!name) return;
  try {
    const domain = { name: "PayeeRegistry", version: "1", chainId: CFG.chainId, verifyingContract: CFG.registryAddress };
    // Registration signatures are single-use: the struct commits to the
    // owner's current nonce (see PayeeRegistry.nonces), so a revoked name
    // cannot be re-listed by replaying an old signature.
    const types = { RegisterName: [
      { name: "name", type: "string" }, { name: "owner", type: "address" }, { name: "nonce", type: "uint256" },
    ] };
    const nonce = await registry.nonces(account);
    const signature = await signer.signTypedData(domain, types, { name, owner: account, nonce });
    const tx = await registry.connect(signer).register(name, account, signature, { type: 0 });
    log("Register tx sent: " + tx.hash);
    await tx.wait();
    log(`Registered "${name}" -> ${account}. Receipt: ` + tx.hash);
    $("checkName").value = name;
    await checkName();
  } catch (e) {
    log("Register failed: " + (e?.reason ?? e?.message ?? e));
    alert("Register failed: " + (e?.reason ?? e?.message ?? e));
  }
}

async function pay(gasless) {
  if (!signer) return alert("Connect your wallet first.");
  const name = $("payName").value.trim();
  const amountStr = $("payAmount").value.trim();
  const order = $("payOrder").value.trim() || ("order-" + Date.now());
  if (!name || !amountStr) return alert("Fill in the payee name and amount.");
  const amount = ethers.parseUnits(amountStr, CFG.tusd8Decimals);
  const paymentId = ethers.keccak256(ethers.toUtf8Bytes(account + ":" + order));
  const out = $("payResult");
  try {
    if (!gasless) {
      const allowance = await token.allowance(account, CFG.checkoutAddress);
      if (allowance < amount) {
        const atx = await token.connect(signer).approve(CFG.checkoutAddress, amount, { type: 0 });
        log("Approve tx: " + atx.hash);
        await atx.wait();
      }
      const tx = await checkout.connect(signer).payByName(name, amount, paymentId, { type: 0 });
      log("Pay tx sent: " + tx.hash);
      await tx.wait();
      out.innerHTML = `Payment submitted: ${txLink(tx.hash)}<br><span class="muted">First payment to a new payee is escrowed — see section 4 to release it.</span>`;
    } else {
      if (!CFG.relayerUrl) return alert("Gasless relay is not configured (set relayerUrl in web/config.js).");
      // Resolve the name FIRST: the EIP-3009 nonce is bound to the resolved
      // payee address, so the relayer cannot substitute another payee.
      // (PayeeGuardCheckout.authorizationNonce(from, payee, paymentId).)
      const [payee, , exists] = await registry.resolve(name);
      if (!exists) return alert(`Payee "${name}" is not registered — refusing to sign a gasless payment.`);
      const validAfter = 0;
      const validBefore = Math.floor(Date.now() / 1000) + 3600;
      const nonce = await checkout.authorizationNonce(account, payee, paymentId);
      const domain = { name: "tUSD8", version: "2", chainId: CFG.chainId, verifyingContract: CFG.tusd8Address };
      const types = { ReceiveWithAuthorization: [
        { name: "from", type: "address" }, { name: "to", type: "address" },
        { name: "value", type: "uint256" }, { name: "validAfter", type: "uint256" },
        { name: "validBefore", type: "uint256" }, { name: "nonce", type: "bytes32" },
      ] };
      const sig = await signer.signTypedData(domain, types, {
        from: account, to: CFG.checkoutAddress, value: amount, validAfter, validBefore, nonce,
      });
      const { v, r, s } = ethers.Signature.from(sig);
      const resp = await fetch(CFG.relayerUrl, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ name, from: account, amount: amount.toString(), paymentId, validAfter, validBefore, v, r, s }),
      });
      const data = await resp.json();
      if (!resp.ok) throw new Error(data.error ?? "relay failed");
      out.innerHTML = `Gasless payment relayed: ${txLink(data.txHash)}<br><span class="muted">You paid no gas — the relayer submitted it.</span>`;
      log("Gasless relayed: " + data.txHash);
    }
    await refreshEscrows();
  } catch (e) {
    const msg = e?.reason ?? e?.message ?? String(e);
    out.innerHTML = `<span class="badge bad">FAILED</span> <span class="muted">${esc(msg)}</span>`;
    log("Pay failed: " + msg);
  }
}

// Chunked event scan (Aevum caps eth_getLogs at 1,000 blocks).
async function refreshEscrows() {
  const list = $("escrowList");
  if (!account) { list.innerHTML = '<span class="muted">Connect your wallet to see your escrows.</span>'; return; }
  list.innerHTML = '<span class="muted">Loading…</span>';
  try {
    const latest = await provider.getBlockNumber();
    const fromBlock = Math.max(0, latest - 100000);
    const filter = checkout.filters.PaymentEscrowed(null, null, account);
    let events = [];
    for (let start = fromBlock; start <= latest; start += 1000) {
      const end = Math.min(start + 999, latest);
      events = events.concat(await checkout.queryFilter(filter, start, end));
    }
    const held = [];
    for (const ev of events) {
      const e = await checkout.escrows(ev.args.escrowId);
      if (Number(e.status) === 1) held.push({ escrowId: ev.args.escrowId, payee: e.payee, amount: e.amount, createdAt: Number(e.createdAt) });
    }
    if (!held.length) {
      list.innerHTML = '<span class="muted">No held escrows. First payments to new payees will appear here.</span>';
      return;
    }
    list.innerHTML = held.map((h) => `
      <div style="border-top:1px solid #334155;padding:10px 0">
        <b>${fmt(h.amount)} tUSD8</b> → <code>${h.payee}</code><br>
        <span class="muted">held since ${new Date(h.createdAt * 1000).toLocaleString()} · ${esc(h.escrowId.slice(0, 18))}…</span><br>
        <button class="secondary" data-release="${h.escrowId}">Release</button>
        <button class="secondary" data-refund="${h.escrowId}">Refund</button>
      </div>`).join("");
    list.querySelectorAll("[data-release]").forEach((b) => b.onclick = () => escrowAction(b.dataset.release, "releaseEscrow"));
    list.querySelectorAll("[data-refund]").forEach((b) => b.onclick = () => escrowAction(b.dataset.refund, "refundEscrow"));
  } catch (e) {
    list.innerHTML = `<span class="badge bad">ERROR</span> <span class="muted">${esc(e?.message ?? e)}</span>`;
  }
}

async function escrowAction(escrowId, fn) {
  try {
    const tx = await checkout.connect(signer)[fn](escrowId, { type: 0 });
    log(`${fn} tx: ${tx.hash}`);
    await tx.wait();
    log(`${fn} confirmed: ${tx.hash}`);
    await refreshEscrows();
  } catch (e) {
    log(`${fn} failed: ` + (e?.reason ?? e?.message ?? e));
  }
}

$("connectBtn").onclick = connect;
$("checkBtn").onclick = checkName;
$("registerBtn").onclick = registerName;
$("payBtn").onclick = () => pay(false);
$("gaslessBtn").onclick = () => pay(true);
$("refreshEscrowsBtn").onclick = refreshEscrows;
initReadOnly();
log("PayeeCheck UI ready. " + (configured() ? "Contracts configured." : "Set contract addresses in web/config.js after deploy."));
