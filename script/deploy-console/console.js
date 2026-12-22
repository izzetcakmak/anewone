// Local deploy console: builds the transactions of script/Deploy.s.sol with SKIP_FIRST_TOKEN=1,
// and leaves every signature to the browser wallet. Served on 127.0.0.1 only, never published.
const MAIN = "0xD4F1254C803662c46D9c21f80F4F3c15FF57e2c9", SECOND = "0x61A4490D589E580eC3D8B29eB87064B1bc61B33f", ZERO = ethers.ZeroAddress;
const NETS = {
  testnet: { id: 5042002, rpc: "https://rpc.testnet.arc.io", name: "Arc Testnet", explorer: "https://testnet.arcscan.app", dex: [ZERO, ZERO, ZERO] },
  mainnet: { id: 5042, rpc: "https://rpc.mainnet.arc.io", name: "Arc", explorer: "https://explorer.arc.io",
    dex: ["0xf0db7b58379503491d857dB50AC9ece64c653918", "0x39654A85A4C05127f5Fd6ED22CAeC077A0fB1377", "0x3600000000000000000000000000000000000000"] },
};
const V0 = ethers.parseEther("4000"), GRAD = ethers.parseEther("5000");
const $ = (i) => document.getElementById(i); let art, wallet, user, busy = false; const found = [];
const net = () => NETS[$("net").value], key = () => "deployed:" + $("net").value;
const rpc = () => new ethers.JsonRpcProvider(net().rpc, net().id, { staticNetwork: true });
const say = (m, c) => { const d = document.createElement("div"); d.textContent = new Date().toLocaleTimeString("tr-TR") + "  " + m; if (c) d.className = c; $("log").prepend(d); };
const rows = (el, list) => { el.replaceChildren(...list.map(([a, b, c]) => { const r = document.createElement("tr"); for (const x of [a, b]) { const t = document.createElement("td"); t.textContent = x; r.append(t); } if (c) r.lastChild.className = c; return r; })); };
// the same endpoint under its other public names: one dropped request must not lose a sent transaction
const alts = () => ["rpc", "rpc.drpc", "rpc.blockdaemon", "rpc.quicknode"].map((h) => new ethers.JsonRpcProvider(net().rpc.replace("//rpc.", "//" + h + "."), net().id, { staticNetwork: true }));
const anyRpc = async (fn) => { let err; for (const p of alts()) try { return await fn(p); } catch (e) { err = e; } finally { p.destroy(); } throw err; };
async function receipt(hash) { for (const end = Date.now() + 180000; Date.now() < end;) { const r = await anyRpc((p) => p.getTransactionReceipt(hash)).catch(() => null); if (r) return r; await new Promise((x) => setTimeout(x, 1500)); } throw new Error("işlem gönderildi ama sonucu okunamadı; sayfayı yenile, tekrar imzalama: " + hash); }
// is the code at `at` this build, byte for byte, apart from the constructor's immutables?
const blank = (hex) => { const h = hex.slice(2).toLowerCase().split(""); for (const { start, length } of art.immutables) h.fill("0", start * 2, (start + length) * 2); return h.join(""); };
const isOurs = async (at) => { const code = await anyRpc((p) => p.getCode(at)); return code.length === art.runtime.length && blank(code) === blank(art.runtime); };
// a deploy this wallet already made with this build, even one the page never heard back about
async function recover() {
  if (!user || localStorage.getItem(key())) return; const n = await anyRpc((p) => p.getTransactionCount(user));
  for (let k = n - 1; k >= Math.max(0, n - 12); k--) { const at = ethers.getCreateAddress({ from: user, nonce: k }); if (await isOurs(at)) { localStorage.setItem(key(), at); say("Bu cüzdanın kurduğu kontrat bulundu: " + at, "ok"); return; } }
}
const n0 = () => new URL(net().rpc).host;
const same = (a, b) => String(a).toLowerCase() === String(b).toLowerCase();
async function paint() {
  const n = net(), at = localStorage.getItem(key()); $("second").textContent = SECOND;
  rows($("params"), [["Başlangıç sanal USDC", "4000"], ["Mezuniyet hedefi", "5000 USDC"], ["Uniswap factory", n.dex[0] === ZERO ? "yok (testnet)" : n.dex[0]], ["Position manager", n.dex[1] === ZERO ? "yok (testnet)" : n.dex[1]], ["Kaynak", "commit " + art.commit + ", solc " + art.compiler], ["İlk coin", "açılmaz (ikinci NOAH yok)"]]);
  const wrong = user && !same(user, MAIN), main = $("net").value === "mainnet";
  $("warn").textContent = wrong ? "Bu, ana cüzdanın değil. " + (main ? "Mainnet'e yalnız ana cüzdanla kurulabilir." : "Kuran cüzdan admin olur ve değişmez.") : ""; $("warn").className = "bad";
  $("who").textContent = user ? "Bağlı: " + user + (wrong ? "" : " (ana cüzdan)") : "Cüzdan bağlı değil.";
  let st = null; const rd = rpc(); if (at) try {
    const c = new ethers.Contract(at, art.abi, rd); const [admin, grad, count, fac, open] = await Promise.all([c.admin(), c.gradTarget(), c.tokensCount(), c.v3Factory(), c.migrationsOpen()]);
    const second = await c.isOwner(SECOND); st = { admin, second, open };
    rows($("state"), [["Adres", at], ["Admin", admin, same(admin, MAIN) ? "ok" : "bad"], ["İkinci owner ekli", second ? "evet" : "hayır", second ? "ok" : ""], ["Mezuniyet hedefi", ethers.formatEther(grad) + " USDC"], ["Coin sayısı", String(count)], ["Uniswap factory", fac], ["Uniswap'e geçiş", open ? "açık" : "kapalı"]]);
  } catch (e) { rows($("state"), [["Adres", at], ["Okunamadı", e.shortMessage || e.message, "bad"]]); }
  else rows($("state"), [["Durum", "Bu ağda henüz kontrat kurulmadı."]]);
  const admin = st && user && same(st.admin, user);
  $("deploy").disabled = busy || !user || !!at || (main && wrong); $("owner").disabled = busy || !admin || st.second;
  $("openBox").hidden = !main; $("open").disabled = busy || !admin || st.open || !main;
}
async function ensureNet() {
  const n = net(), hex = "0x" + n.id.toString(16);
  const add = () => wallet.request({ method: "wallet_addEthereumChain", params: [{ chainId: hex, chainName: n.name, rpcUrls: [n.rpc], nativeCurrency: { name: "USDC", symbol: "USDC", decimals: 18 }, blockExplorerUrls: [n.explorer] }] });
  const switchTo = () => wallet.request({ method: "wallet_switchEthereumChain", params: [{ chainId: hex }] });
  // the wallet reads and sends through its own saved endpoint, which may be one that has closed
  const alive = async () => { try { return !!(await Promise.race([wallet.request({ method: "eth_getBlockByNumber", params: ["latest", false] }), new Promise((_, no) => setTimeout(no, 10000))])); } catch { return false; } };
  try { await switchTo(); } catch (e) { if (e.code === 4001) throw e; await add(); }
  if (!(await alive())) {
    say("Cüzdanındaki " + n.name + " kaydı ağa ulaşamıyor. Yeni adresi öneriyorum, cüzdanda onayla: " + n.rpc, "bad");
    await add(); await switchTo();
    if (!(await alive())) throw new Error("cüzdan hâlâ ağa ulaşamıyor; " + n.name + " ağının RPC adresini cüzdan ayarlarından " + n.rpc + " yap");
    say("Cüzdan ağa bağlandı.", "ok");
  }
  const now = Number(BigInt(await wallet.request({ method: "eth_chainId" }))); if (now !== n.id) throw new Error("Cüzdan yanlış ağda: " + now);
}
async function send(label, tx) {
  if (busy) return; busy = true; await paint();
  try {
    await ensureNet(); const p = rpc();
    const gas = await p.estimateGas({ from: user, ...tx }).catch((e) => { throw new Error("sayfa ağa ulaşamadı (" + n0() + "): " + (e.shortMessage || e.message)); });
    say(label + ": cüzdanda onayla (tahmini gaz " + gas + ")");
    const hash = await wallet.request({ method: "eth_sendTransaction", params: [{ from: user, ...tx, gas: "0x" + (gas * 12n / 10n).toString(16) }] })
      .catch((e) => { if (e.code === 4001) throw e; throw new Error("cüzdan gönderemedi: " + e.message); });
    say(label + ": gönderildi " + hash); localStorage.setItem("lastTx:" + $("net").value, hash);
    const r = await receipt(hash); if (r.status !== 1) throw new Error("işlem zincirde başarısız oldu");
    say(label + ": tamam, blok " + r.blockNumber, "ok"); return r;
  } catch (e) { say(label + ": " + (e.code === 4001 || e.code === "ACTION_REJECTED" ? "cüzdanda reddedildi, bir şey gönderilmedi" : e.shortMessage || e.message), "bad"); }
  finally { busy = false; await paint(); }
}
$("deploy").onclick = async () => {
  if (localStorage.getItem(key())) return;
  try { await recover(); } catch (e) { return say("Önceki kurulum var mı bakılamadı, bu yüzden kurmuyorum: " + e.message, "bad"); }
  if (localStorage.getItem(key())) return paint();
  const args = ethers.AbiCoder.defaultAbiCoder().encode(["uint256", "uint256", "address", "address", "address"], [V0, GRAD, ...net().dex]);
  const r = await send("Kurulum", { data: art.bytecode + args.slice(2) }); if (r) { localStorage.setItem(key(), r.contractAddress); say("Yeni kontrat: " + r.contractAddress, "ok"); await paint(); } else { await recover().catch(() => {}); await paint(); }
};
const call = (label, fn, a) => send(label, { to: localStorage.getItem(key()), data: new ethers.Interface(art.abi).encodeFunctionData(fn, a) });
$("owner").onclick = () => call("İkinci owner", "addOwner", [SECOND]); $("open").onclick = () => call("Uniswap'e geçiş", "setMigrationsOpen", [true]);
const refresh = async () => { await paint(); await recover().catch((e) => say("Önceki kurulum aranamadı: " + e.message, "bad")); await paint(); };
$("net").onchange = refresh;
async function connect(p) { wallet = p; const set = (a) => { user = a[0] ? ethers.getAddress(a[0]) : null; refresh(); }; set(await p.request({ method: "eth_requestAccounts" })); p.on && p.on("accountsChanged", set); }
addEventListener("eip6963:announceProvider", (e) => { const d = e.detail; if (found.some((x) => x.info.uuid === d.info.uuid)) return; found.push(d); const b = document.createElement("button"); b.textContent = d.info.name; b.onclick = () => connect(d.provider).catch((x) => say(x.message, "bad")); $("wallets").append(b, " "); });
(async () => { art = await (await fetch("ANewOne.json", { cache: "no-store" })).json(); dispatchEvent(new Event("eip6963:requestProvider")); await paint(); })();
