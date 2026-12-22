// Usa la app instalada como una persona: entra, cambia la clave, elige la carpeta de copia,
// importa un CSV y abre los dos PDF de nómina. Habla con la ventana por el puerto de
// depuración de WebView2, así el programa no necesita código de prueba.
//
// Uso: node probar_ventana.mjs <puerto> <marcaciones.csv> <carpeta de copia>
import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import { setTimeout as pausa } from "node:timers/promises";

const [puerto, csv, carpeta] = process.argv.slice(2);
const claveNueva = randomBytes(12).toString("hex");

const paginas = async () =>
  (await (await fetch(`http://127.0.0.1:${puerto}/json/list`)).json()).filter((p) => p.type === "page");

async function hasta(que, condicion, segundos = 30) {
  const limite = Date.now() + segundos * 1000;
  let ultimo;
  while (Date.now() < limite) {
    try {
      ultimo = await condicion();
      if (ultimo) return ultimo;
    } catch (error) {
      ultimo = error.message; // la página puede estar cambiando
    }
    await pausa(250);
  }
  throw new Error(`no pasó: ${que} (último valor: ${ultimo}, página: ${await js("location.href + ' ' + document.body.innerText.slice(0, 300)")})`);
}

const principal = await (async () => {
  for (let i = 0; i < 240; i++) {
    const p = await paginas().catch(() => []);
    const lista = p.find((x) => x.url.includes("/users/sign_in"));
    if (lista) return lista;
    await pausa(500);
  }
  throw new Error("la ventana no llegó al login");
})();

const ws = new WebSocket(principal.webSocketDebuggerUrl);
await new Promise((listo, error) => { ws.onopen = listo; ws.onerror = error; });
const pendientes = new Map();
let numero = 0;
ws.onmessage = ({ data }) => {
  const { id, result, error } = JSON.parse(data);
  const p = pendientes.get(id);
  if (!p) return;
  pendientes.delete(id);
  error ? p.reject(new Error(error.message)) : p.resolve(result);
};
const cdp = (method, params = {}) =>
  new Promise((resolve, reject) => {
    pendientes.set(++numero, { resolve, reject });
    ws.send(JSON.stringify({ id: numero, method, params }));
  });
async function js(expression) {
  const { result, exceptionDetails } = await cdp("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
  if (exceptionDetails) throw new Error(exceptionDetails.exception?.description ?? exceptionDetails.text);
  return result.value;
}
const ruta = () => js("location.pathname");
const ir = async (destino) => {
  await js(`location.href = ${JSON.stringify(destino)}`);
  await hasta(`abrir ${destino}`, async () => (await ruta()) === destino && (await js("document.readyState")) === "complete");
};
const escribir = (selector, valor) =>
  js(`(() => { const c = document.querySelector(${JSON.stringify(selector)}); c.value = ${JSON.stringify(valor)}; c.dispatchEvent(new Event("input", { bubbles: true })); return true; })()`);
const enviar = (selector) => js(`document.querySelector(${JSON.stringify(selector)}).form.requestSubmit()`);
const dice = (texto) => js(`document.body.innerText.includes(${JSON.stringify(texto)})`);
const listo = (que) => console.log(`ok ${que}`);

await hasta("cargar el login", () => js("!!document.querySelector('[name=\"user[email]\"]')"));
await escribir('[name="user[email]"]', "admin@multicarnes.com");
await escribir('[name="user[password]"]', "123456");
await enviar('[name="user[password]"]');
await hasta("pedir el cambio de clave", async () => /^\/users\/\d+\/edit$/.test(await ruta()));
await escribir('[name="user[password]"]', claveNueva);
await escribir('[name="user[password_confirmation]"]', claveNueva);
await enviar('[name="user[password]"]');
await hasta("aceptar la clave nueva", () => dice("Usuario actualizado"));
await ir("/");
listo("login y cambio de clave");

await ir("/admin/settings");
await escribir('[name="settings[external_backup_dir]"]', carpeta);
await enviar('[name="settings[external_backup_dir]"]');
await hasta("guardar la carpeta de copia", () => dice("actualizadas correctamente"));
listo("carpeta de copia externa");

await ir("/events");
const { root } = await cdp("DOM.getDocument");
const { nodeId } = await cdp("DOM.querySelector", { nodeId: root.nodeId, selector: 'input[type="file"]' });
await cdp("DOM.setFileInputFiles", { nodeId, files: [csv] });
await enviar('input[type="file"]');
await hasta("importar el CSV", () => dice("2 eventos nuevos, 0 duplicados"));
listo("importar CSV");

const pdfs = async () => (await paginas()).filter((p) => p.url.includes(".pdf")).length;
await ir("/payrolls/1");
await js(`document.querySelector('a[href$=".pdf"]').click()`);
await hasta("abrir el PDF desde la nómina", async () => (await pdfs()) === 1);
await ir("/payrolls");
await js(`document.querySelector('a[href$=".pdf"]').click()`);
await hasta("abrir el PDF desde la lista", async () => (await pdfs()) === 2);
assert.equal(await ruta(), "/payrolls", "la ventana principal no debe irse al PDF");
listo("dos PDF en ventanas aparte");
ws.close();
