import {decodeBundle, previewModel, previewTexture} from "./renderer.js";
import {playbackControls,partControls,axisOverlay} from "./inspector.js";
const byId = id => document.getElementById(id);
const ui = Object.fromEntries(["status", "search", "package", "kind", "assets", "detail"].map(id => [id, byId(id)]));
let catalog, selected, bundlePromise, cleanup;
let selectionRevision = 0;
function element(tag, value) {
  const node = document.createElement(tag);
  node.textContent = value;
  return node;
}
function options(control, values, label) {
  const previous = control.value;
  control.replaceChildren(new Option(label, ""), ...values.map(value => new Option(value, value)));
  if (values.includes(previous)) control.value = previous;
}
async function inspect(id) {
  const revision = ++selectionRevision;
  cleanup?.(); cleanup = undefined;
  selected = id;
  const asset = catalog.assets.find(asset => asset.id === id);
  ui.detail.replaceChildren(element("h2", asset?.id ?? "Select an asset"));
  if (!asset) return;
  const info = element("dl", "");
  for (const [label, value] of Object.entries({
    Repository: asset.package, Type: asset.kind,
    Format: asset.artifact?.format ?? "Graph declaration",
    Bytes: asset.artifact?.size ?? 0,
    Dependencies: asset.depends_on.join(", ") || "None"
  })) info.append(element("dt", label), element("dd", value));
  ui.detail.append(info);
  const link = element("a", "Download cooked bundle");
  link.href = catalog.bundle;
  ui.detail.append(link);
  if (!["model","mesh","texture"].includes(asset.kind)) return;
  const canvas = document.createElement("canvas");
  canvas.className = "preview";
  const status = element("p", "Loading cooked preview…");
  ui.detail.prepend(canvas, status);
  try {
    const bundle = await bundlePromise;
    if (revision !== selectionRevision) return;
    if (asset.kind === "texture") {
      previewTexture(canvas,bundle.texture(asset.id));status.textContent = "Cooked RGBA8 texture";
    } else {
      const rig = catalog.rigs?.[asset.model?.rig];
      const playback = {};
      axisOverlay(canvas,playback);
      cleanup = previewModel(canvas,bundle,asset,rig,playback);
      if(rig?.clips.length)ui.detail.prepend(playbackControls(rig,playback));
      if(asset.model?.parts.length)ui.detail.append(partControls(asset,rig,playback));
      status.textContent = "Rest pose · drag to orbit · scroll to zoom";
    }
  } catch(e) {if(revision === selectionRevision){(canvas.closest(".preview-wrap")??canvas).remove();status.textContent = e.message;}}
}
function render() {
  const query = ui.search.value.toLowerCase();
  const assets = catalog.assets.filter(asset =>
    (!ui.package.value || asset.package === ui.package.value) &&
    (!ui.kind.value || asset.kind === ui.kind.value) && asset.id.toLowerCase().includes(query));
  ui.assets.replaceChildren(...assets.map(asset => {
    const button = element("button", asset.name);
    button.type = "button";
    button.append(element("small", asset.package + " · " + asset.kind));
    button.addEventListener("click", () => inspect(asset.id));
    return button;
  }));
  ui.status.textContent = assets.length + " of " + catalog.assets.length + " assets";
}
for (const control of [ui.search, ui.package, ui.kind]) control.addEventListener("input", () => catalog && render());
try {
  const response = await fetch("catalog.json", {cache: "no-store"});
  if (!response.ok) throw Error("Catalog HTTP " + response.status);
  catalog = await response.json();
  if (catalog.version !== 1) throw Error("Unsupported catalog version");
  options(ui.package, catalog.packages.map(pkg => pkg.id), "All repositories");
  options(ui.kind, [...new Set(catalog.assets.map(asset => asset.kind))].sort(), "All types");
  bundlePromise = fetch(catalog.bundle).then(r => {if(!r.ok)throw Error("Bundle HTTP "+r.status);return r.arrayBuffer();}).then(decodeBundle);
  bundlePromise.catch(e=>{ui.status.textContent=e.message;});
  render();
  const remembered=sessionStorage.getItem("manyfold-selection");sessionStorage.removeItem("manyfold-selection");
  const first = catalog.assets.find(a=>a.id===remembered) ?? catalog.assets.find(a=>a.kind==="model") ?? catalog.assets.find(a=>a.kind==="mesh");
  if(first) inspect(first.id);
} catch (error) { ui.status.textContent = error.message; }
