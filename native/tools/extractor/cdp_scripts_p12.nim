## Phase 11-12 Chrome DevTools JS extractors: ARIA, reactive data-bind, compiled CSS class deltas, and split-docking.
## Imported cleanly by tools/extractor/cdp_scripts.nim.

const
  P12JsHelpers* = r"""
function ssColorEq(a, b) {
  return a.r === b.r && a.g === b.g && a.b === b.b && a.a === b.a;
}

function ssExtractClassDeltas(el, probe) {
  const rawList = (el.getAttribute("data-classes") || "").trim();
  if (!rawList) return [];
  const names = rawList.split(",").map(s => s.trim()).filter(Boolean);
  if (names.length === 0) return [];
  const wasActive = new Set(Array.from(el.classList));
  for (const cls of names) el.classList.remove(cls);
  const baseCs = getComputedStyle(el);
  const baseStyle = ssReadVisualStyle(el, probe);
  const baseVisible = !el.hasAttribute("hidden") && baseCs.display !== "none" && baseCs.visibility !== "hidden";
  const out = [];
  for (const cls of names) {
    el.classList.add(cls);
    const cs = getComputedStyle(el);
    const st = ssReadVisualStyle(el, probe);
    const vis = !el.hasAttribute("hidden") && cs.display !== "none" && cs.visibility !== "hidden";
    const d = { className: cls };
    let changed = false;
    if (!ssColorEq(st.bgColor, baseStyle.bgColor)) { d.bgColor = st.bgColor; changed = true; }
    if (!ssColorEq(st.borderColor, baseStyle.borderColor)) { d.borderColor = st.borderColor; changed = true; }
    if (!ssColorEq(st.textColor, baseStyle.textColor)) { d.textColor = st.textColor; changed = true; }
    if (Math.abs(st.borderWidth - baseStyle.borderWidth) > 0.01) { d.borderWidth = st.borderWidth; changed = true; }
    if (Math.abs(st.radius - baseStyle.radius) > 0.01) { d.radius = st.radius; changed = true; }
    if (Math.abs(st.opacity - baseStyle.opacity) > 0.01) { d.opacity = st.opacity; changed = true; }
    if (vis !== baseVisible) { d.visible = vis; changed = true; }
    if (changed) out.push(d);
    el.classList.remove(cls);
  }
  for (const cls of names) {
    if (wasActive.has(cls)) el.classList.add(cls);
  }
  return out;
}

function ssApplyP11AndP12(el, out, probe) {
  const rawRole = (el.getAttribute("role") || "").trim().toLowerCase();
  const roleMap = ["group", "button", "textbox", "list", "dialog", "link", "heading"];
  const tagRole = /^H[1-6]$/.test(el.tagName) ? "heading" : "";
  const a11yRole = roleMap.includes(rawRole) ? rawRole : tagRole;
  if (a11yRole) out.a11yRole = a11yRole;
  const a11yLabel = (el.getAttribute("aria-label") || el.getAttribute("alt") || "").trim();
  if (a11yLabel) out.a11yLabel = a11yLabel;

  const bindKey = (el.getAttribute("data-bind") || "").trim();
  if (bindKey) {
    out.bindKey = bindKey;
    const ba = (el.getAttribute("data-bind-attr") || "text").trim();
    if (["text", "value", "visible", "disabled"].includes(ba)) out.bindAttr = ba;
  }
  const activeAttr = (el.getAttribute("data-active-classes") || "").trim();
  if (activeAttr) {
    out.activeClasses = activeAttr.split(",").map(s => s.trim()).filter(Boolean);
  }
  const deltas = ssExtractClassDeltas(el, probe);
  if (deltas.length > 0) out.classDeltas = deltas;

  const dock = (el.getAttribute("data-dock") || "").trim().toLowerCase();
  if (["left", "right", "top", "bottom", "center", "floating"].includes(dock)) {
    out.dockZone = dock;
    const dt = (el.getAttribute("data-dock-title") || "").trim();
    if (dt) out.dockTitle = dt;
    const sr = parseFloat(el.getAttribute("data-split-ratio") || "");
    if (!Number.isNaN(sr) && sr > 0 && sr <= 1) out.splitRatio = sr;
  }
}
"""
