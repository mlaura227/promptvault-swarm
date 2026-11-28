"use strict";
const $ = (id) => document.getElementById(id);
let prompts = [];
let loaded = false;
const observedInstances = new Set();

async function api(path, options = {}) {
  const response = await fetch(`/api/${path}`, { cache: "no-store", ...options });
  if (!response.ok) {
    const body = await response.json().catch(() => ({}));
    const detail = typeof body.detail === "string" ? body.detail : `Request failed (${response.status}).`;
    throw new Error(detail);
  }
  if (response.status === 204) return null;
  return response.json();
}
function message(id, text, error = false) {
  $(id).textContent = text;
  $(id).dataset.error = String(error);
}
function render() {
  if (!loaded) return;
  $("total").textContent = prompts.length;
  $("categories").textContent = new Set(prompts.map((p) => p.category)).size;
  const query = $("search").value.trim().toLowerCase();
  const category = $("filter").value;
  const visible = prompts.filter((p) => (!category || p.category === category) &&
    `${p.name} ${p.content}`.toLowerCase().includes(query));
  $("count").textContent = `${visible.length} of ${prompts.length} prompts`;
  const expanded = new Set([...$("list").querySelectorAll("details[open]")].map((el) => el.dataset.id));
  $("list").replaceChildren();
  if (!visible.length) {
    const empty = document.createElement("p");
    empty.className = "muted";
    empty.textContent = "No matching prompts. Create one or change your filters.";
    $("list").append(empty);
  }
  for (const p of visible) {
    const card = document.createElement("details");
    card.className = "prompt";
    card.dataset.id = String(p.id);
    card.open = expanded.has(String(p.id));
    const title = document.createElement("summary");
    const name = document.createElement("span");
    name.textContent = p.name;
    const tag = document.createElement("span");
    tag.className = "category-tag";
    tag.textContent = p.category;
    title.append(name, tag);
    const meta = document.createElement("p");
    meta.className = "meta";
    meta.textContent = `${p.category} · v${p.version} · ${new Date(p.created_at).toLocaleString()}`;
    const content = document.createElement("pre");
    content.textContent = p.content;
    const copy = document.createElement("button");
    copy.type = "button";
    copy.className = "secondary small";
    copy.textContent = "Copy prompt";
    copy.addEventListener("click", async () => {
      try { await navigator.clipboard.writeText(p.content); message("library-message", "Prompt copied."); }
      catch { message("library-message", "Clipboard unavailable. Select and copy the prompt text manually.", true); }
    });
    const remove = document.createElement("button");
    remove.type = "button";
    remove.className = "danger small";
    remove.textContent = "Delete prompt";
    remove.addEventListener("click", async () => {
      if (!window.confirm(`Permanently delete "${p.name}"?`)) return;
      remove.disabled = true;
      try {
        await api(`prompts/${p.id}`, { method: "DELETE" });
        prompts = prompts.filter((item) => item.id !== p.id);
        render();
        message("library-message", "Prompt deleted.");
      } catch (error) {
        message("library-message", error.message, true);
      } finally { remove.disabled = false; }
    });
    const actions = document.createElement("div");
    actions.className = "prompt-actions";
    actions.append(copy, remove);
    card.append(title, meta, content, actions);
    $("list").append(card);
  }
}
async function probe() {
  if ($("probe").disabled) return;
  $("probe").disabled = true;
  try {
    const data = await api("instance");
    $("instance").textContent = data.instance;
    observedInstances.add(data.instance);
    $("probe-time").textContent = `Last sample · ${new Date().toLocaleTimeString()}`;
    $("observed").textContent = `Observed instances: ${observedInstances.size} · this page session`;
  } catch {
    $("instance").textContent = "Unavailable";
    $("probe-time").textContent = "Probe failed";
  } finally { $("probe").disabled = false; }
}
async function checkStatus() {
  try { await api("ready"); $("status").textContent = "API + database ready"; $("status").dataset.state = "ok"; }
  catch { $("status").textContent = "Service unavailable"; $("status").dataset.state = "error"; }
}
async function refresh() {
  $("refresh").disabled = true;
  try { prompts = await api("prompts"); loaded = true; render(); message("library-message", ""); }
  catch (error) { message("library-message", error.message, true); if (!loaded) $("count").textContent = "Unable to load prompts"; }
  finally { $("refresh").disabled = false; }
  await Promise.all([probe(), checkStatus()]);
}
$("create-form").addEventListener("submit", async (event) => {
  event.preventDefault();
  const payload = Object.fromEntries(new FormData(event.currentTarget));
  for (const key of Object.keys(payload)) payload[key] = payload[key].trim();
  if (Object.values(payload).some((v) => !v)) { message("form-message", "All fields are required.", true); return; }
  $("save").disabled = true;
  try {
    await api("prompts", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(payload) });
    $("create-form").reset(); $("search").value = ""; $("filter").value = "";
    message("form-message", "Prompt saved successfully."); await refresh();
  } catch (error) { message("form-message", error.message, true); }
  finally { $("save").disabled = false; }
});
$("search").addEventListener("input", render);
$("filter").addEventListener("change", render);
$("refresh").addEventListener("click", refresh);
$("probe").addEventListener("click", probe);
refresh();
