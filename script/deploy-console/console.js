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
const same = (a, b) => String(a).toLowerCase() === String(b).toLowerCase();
async function paint() {
  const n = net(), at = localStorage.getItem(key()); $("second").textContent = SECOND;
  rows($("params"), [["Başlangıç sanal USDC", "4000"], ["Mezuniyet hedefi", "5000 USDC"], ["Uniswap factory", n.dex[0] === ZERO ? "yok (testnet)" : n.dex[0]], ["Position manager", n.dex[1] === ZERO ? "yok (testnet)" : n.dex[1]], ["Kaynak", "commit " + art.commit + ", solc " + art.compiler], ["İlk coin", "açılmaz (ikinci NOAH yok)"]]);
  const wrong = user && !same(user, MAIN), main = $("net").value === "mainnet";
  $("warn").textContent = wrong ? "Bu, ana cüzdanın değil. " + (main ? "Mainnet'e yalnız ana cüzdanla kurulabilir." : "Kuran cüzdan admin olur ve değişmez.") : ""; $("warn").className = "bad";
  $("who").textContent = user ? "Bağlı: " + user + (wrong ? "" : " (ana cüzdan)") : "Cüzdan bağlı değil.";
  let st = null; if (at) try {
    const c = new ethers.Contract(at, art.abi, rpc()); const [admin, grad, count, fac, open] = await Promise.all([c.admin(), c.gradTarget(), c.tokensCount(), c.v3Factory(), c.migrationsOpen()]);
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
  try { await wallet.request({ method: "wallet_switchEthereumChain", params: [{ chainId: hex }] }); }
  catch (e) { if (e.code === 4001) throw e; await wallet.request({ method: "wallet_addEthereumChain", params: [{ chainId: hex, chainName: n.name, rpcUrls: [n.rpc], nativeCurrency: { name: "USDC", symbol: "USDC", decimals: 18 }, blockExplorerUrls: [n.explorer] }] }); }
  const now = Number(BigInt(await wallet.request({ method: "eth_chainId" }))); if (now !== n.id) throw new Error("Cüzdan yanlış ağda: " + now);
}
async function send(label, tx) {
  if (busy) return; busy = true; await paint();
  try {
    await ensureNet(); const p = rpc(), gas = await p.estimateGas({ from: user, ...tx });
    say(label + ": cüzdanda onayla (tahmini gaz " + gas + ")");
    const hash = await wallet.request({ method: "eth_sendTransaction", params: [{ from: user, ...tx, gas: "0x" + (gas * 12n / 10n).toString(16) }] });
    say(label + ": gönderildi " + hash); localStorage.setItem("lastTx:" + $("net").value, hash);
    const r = await p.waitForTransaction(hash, 1, 120000); if (!r || r.status !== 1) throw new Error("işlem zincirde başarısız oldu");
    say(label + ": tamam, blok " + r.blockNumber, "ok"); return r;
  } catch (e) { say(label + ": " + (e.code === 4001 || e.code === "ACTION_REJECTED" ? "cüzdanda reddedildi, bir şey gönderilmedi" : e.shortMessage || e.message), "bad"); }
  finally { busy = false; await paint(); }
}
$("deploy").onclick = async () => {
  if (localStorage.getItem(key())) return; const args = ethers.AbiCoder.defaultAbiCoder().encode(["uint256", "uint256", "address", "address", "address"], [V0, GRAD, ...net().dex]);
  const r = await send("Kurulum", { data: art.bytecode + args.slice(2) }); if (r) { localStorage.setItem(key(), r.contractAddress); say("Yeni kontrat: " + r.contractAddress, "ok"); await paint(); }
};
const call = (label, fn, a) => send(label, { to: localStorage.getItem(key()), data: new ethers.Interface(art.abi).encodeFunctionData(fn, a) });
$("owner").onclick = () => call("İkinci owner", "addOwner", [SECOND]); $("open").onclick = () => call("Uniswap'e geçiş", "setMigrationsOpen", [true]);
$("net").onchange = paint;
async function connect(p) { wallet = p; const set = (a) => { user = a[0] ? ethers.getAddress(a[0]) : null; paint(); }; set(await p.request({ method: "eth_requestAccounts" })); p.on && p.on("accountsChanged", set); }
addEventListener("eip6963:announceProvider", (e) => { const d = e.detail; if (found.some((x) => x.info.uuid === d.info.uuid)) return; found.push(d); const b = document.createElement("button"); b.textContent = d.info.name; b.onclick = () => connect(d.provider).catch((x) => say(x.message, "bad")); $("wallets").append(b, " "); });
(async () => { art = await (await fetch("ANewOne.json")).json(); dispatchEvent(new Event("eip6963:requestProvider")); await paint(); })();
