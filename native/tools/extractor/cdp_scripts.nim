## Browser-side JavaScript helpers evaluated inside headless Chrome via CDP.
## Kept separate from cdp_session.nim to respect the <=350-LOC file ceiling.

import std/strformat
import ./[cdp_scripts_p10, cdp_scripts_p12, cdp_scripts_p8, cdp_scripts_scene, cdp_scripts_v2, cdp_scripts_widgets]

const
  WaitReadyJs* = """
(async () => {
  if (document.readyState !== "complete") {
    await new Promise((resolve) => window.addEventListener("load", resolve, { once: true }));
  }
  await document.fonts.ready;
  return true;
})()
"""

  FreezeTransitionsJs* = """
(() => {
  let el = document.getElementById("__ss_freeze");
  if (!el) {
    el = document.createElement("style");
    el.id = "__ss_freeze";
    el.textContent = "* { transition: none !important; animation: none !important; }";
    document.head.appendChild(el);
  }
  return true;
})()
"""

  WaitTwoFramesJs* = """
(async () => {
  await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
  return true;
})()
"""

  SharedJsHelpers = """
function ssEnsureProbe() {
  let probe = document.getElementById("__ss_probe");
  if (!probe) {
    probe = document.createElement("span");
    probe.id = "__ss_probe";
    probe.style.display = "none";
    document.body.appendChild(probe);
  }
  return probe;
}

function ssParseRgba(raw, fallback) {
  if (!raw || raw === "transparent") return raw === "transparent" ? { r: 0, g: 0, b: 0, a: 0 } : fallback;
  const m = raw.match(/rgba?\(\s*([\d.]+)[,\s]+([\d.]+)[,\s]+([\d.]+)(?:[,\/\s]+([\d.]+%?))?\s*\)/i);
  if (!m) return fallback;
  let a = 1.0;
  if (m[4] !== undefined) {
    a = m[4].endsWith("%") ? parseFloat(m[4]) / 100.0 : parseFloat(m[4]);
  }
  return {
    r: Math.max(0, Math.min(255, Math.round(parseFloat(m[1])))),
    g: Math.max(0, Math.min(255, Math.round(parseFloat(m[2])))),
    b: Math.max(0, Math.min(255, Math.round(parseFloat(m[3])))),
    a: Math.max(0, Math.min(255, Math.round(a * 255)))
  };
}

function ssResolveCssColor(probe, rawExpr, fallback) {
  if (!rawExpr) return fallback;
  const trimmed = rawExpr.trim();
  if (!trimmed) return fallback;
  probe.style.color = "";
  probe.style.color = trimmed;
  if (!probe.style.color) return fallback;
  return ssParseRgba(getComputedStyle(probe).color, fallback);
}

function ssReadVisualStyle(el, probe) {
  const cs = getComputedStyle(el);
  const bg = ssParseRgba(cs.backgroundColor, { r: 0, g: 0, b: 0, a: 0 });
  const borderCol = ssParseRgba(cs.borderTopColor, { r: 0, g: 0, b: 0, a: 0 });
  const bt = cs.borderTopStyle === "none" ? 0 : (parseFloat(cs.borderTopWidth) || 0);
  const br = cs.borderRightStyle === "none" ? 0 : (parseFloat(cs.borderRightWidth) || 0);
  const bb = cs.borderBottomStyle === "none" ? 0 : (parseFloat(cs.borderBottomWidth) || 0);
  const bl = cs.borderLeftStyle === "none" ? 0 : (parseFloat(cs.borderLeftWidth) || 0);
  const uniformBorder = (bt > 0 && Math.abs(bt - br) < 0.01 && Math.abs(bt - bb) < 0.01 && Math.abs(bt - bl) < 0.01) ? bt : 0;
  const anyBorder = (bt > 0 || br > 0 || bb > 0 || bl > 0);
  const cTop = bt > 0 ? ssParseRgba(cs.borderTopColor, { r: 0, g: 0, b: 0, a: 0 }) : { r: 0, g: 0, b: 0, a: 0 };
  const cRight = br > 0 ? ssParseRgba(cs.borderRightColor, { r: 0, g: 0, b: 0, a: 0 }) : { r: 0, g: 0, b: 0, a: 0 };
  const cBottom = bb > 0 ? ssParseRgba(cs.borderBottomColor, { r: 0, g: 0, b: 0, a: 0 }) : { r: 0, g: 0, b: 0, a: 0 };
  const cLeft = bl > 0 ? ssParseRgba(cs.borderLeftColor, { r: 0, g: 0, b: 0, a: 0 }) : { r: 0, g: 0, b: 0, a: 0 };
  const sameBorderCols = JSON.stringify(cTop) === JSON.stringify(cRight) && JSON.stringify(cTop) === JSON.stringify(cBottom) && JSON.stringify(cTop) === JSON.stringify(cLeft);
  const needsEdgeBorders = anyBorder && (uniformBorder === 0 || !sameBorderCols);
  const rtl = Math.max(0, parseFloat(cs.borderTopLeftRadius) || 0);
  const rtr = Math.max(0, parseFloat(cs.borderTopRightRadius) || 0);
  const rbr = Math.max(0, parseFloat(cs.borderBottomRightRadius) || 0);
  const rbl = Math.max(0, parseFloat(cs.borderBottomLeftRadius) || 0);
  const needsAsymRadii = Math.abs(rtl - rtr) > 0.01 || Math.abs(rtl - rbr) > 0.01 || Math.abs(rtl - rbl) > 0.01;
  const shadow = ssParseShadow(cs.boxShadow);
  const gradient = ssParseGradient(cs.backgroundImage);
  const fs = Math.max(1, parseFloat(cs.fontSize) || 14);
  const lh = cs.lineHeight === "normal" ? fs * 1.2 : (parseFloat(cs.lineHeight) || fs * 1.2);
  let fw = 400;
  if (cs.fontWeight === "bold") fw = 700;
  else if (cs.fontWeight !== "normal") fw = Math.max(100, Math.min(900, parseInt(cs.fontWeight, 10) || 400));
  const ta = cs.textAlign === "center" ? "center" : ((cs.textAlign === "right" || cs.textAlign === "end") ? "right" : "left");
  const selRaw = cs.getPropertyValue("--ss-selection-color");
  const styleOut = {
    bgColor: bg,
    borderColor: borderCol,
    textColor: ssParseRgba(cs.color, { r: 230, g: 236, b: 245, a: 255 }),
    selectionColor: ssResolveCssColor(probe, selRaw, { r: 51, g: 122, b: 255, a: 110 }),
    borderWidth: uniformBorder,
    radius: rtl,
    fontSize: fs,
    lineHeight: lh,
    fontWeight: fw,
    opacity: Math.max(0, Math.min(1, parseFloat(cs.opacity ?? "1"))),
    padding: {
      top: Math.max(0, parseFloat(cs.paddingTop) || 0),
      right: Math.max(0, parseFloat(cs.paddingRight) || 0),
      bottom: Math.max(0, parseFloat(cs.paddingBottom) || 0),
      left: Math.max(0, parseFloat(cs.paddingLeft) || 0)
    },
    textAlign: ta
  };
  if (needsAsymRadii) {
    styleOut.radii = { topLeft: rtl, topRight: rtr, bottomRight: rbr, bottomLeft: rbl };
  }
  if (needsEdgeBorders) {
    styleOut.edgeWidths = { top: bt, right: br, bottom: bb, left: bl };
    styleOut.edgeColors = { top: cTop, right: cRight, bottom: cBottom, left: cLeft };
  }
  if (shadow) styleOut.shadow = shadow;
  if (gradient) styleOut.gradient = gradient;
  const tr = ssParseMatrixTransform(cs.transform);
  if (tr.hasTransform) {
    styleOut.transform = {
      translateX: tr.translateX, translateY: tr.translateY,
      scaleX: tr.scaleX, scaleY: tr.scaleY
    };
  }
  return styleOut;
}
""" & V2JsHelpers & P8JsHelpers & P10JsHelpers & P12JsHelpers & WidgetJsHelpers & SceneJsHelpers

  ExtractMotionJs* = "(() => {\n" & SharedJsHelpers & """
  const SEL = "[data-panel],[data-id],[data-input],[data-viewport],[data-scene2d],[data-scene3d],[data-textarea],[data-rich],[data-table],[data-checkbox],[data-radio],[data-select],[data-slider]";
  const probe = ssEnsureProbe();
  const rawEls = Array.from(document.querySelectorAll(SEL));
  const items = [];
  for (let i = 0; i < rawEls.length; i++) {
    const zRaw = parseInt(getComputedStyle(rawEls[i]).zIndex, 10);
    items.push({ el: rawEls[i], domIdx: i, z: Number.isNaN(zRaw) ? 0 : zRaw });
  }
  items.sort((a, b) => (a.z !== b.z) ? (a.z - b.z) : (a.domIdx - b.domIdx));
  const animations = ssCollectKeyframes(probe);
  const byIdx = items.map((it) => {
    const el = it.el;
    const cs = getComputedStyle(el);
    const r = el.getBoundingClientRect();
    const m = {};
    const trs = ssReadTransitions(cs);
    if (trs.length > 0) m.transitions = trs;
    const anim = ssReadAnimationSpec(cs);
    if (anim) m.animation = anim;
    const ov = ssExtractOverlay(el, cs, r, probe);
    if (ov) {
      m.overlay = ov;
      m.overlayInitialOpen = el.getAttribute("data-overlay-open") !== "false";
    }
    return m;
  });
  return JSON.stringify({ animations, byIdx });
})()
"""

  DiscoverR1Js* = "(() => {\n" & SharedJsHelpers & """
  const SEL = "[data-panel],[data-id],[data-input],[data-viewport],[data-scene2d],[data-scene3d],[data-textarea],[data-rich],[data-table],[data-checkbox],[data-radio],[data-select],[data-slider]";
  const probe = ssEnsureProbe();
  const rawEls = Array.from(document.querySelectorAll(SEL));
  const items = [];
  const seenIds = new Set();
  for (let i = 0; i < rawEls.length; i++) {
    const el = rawEls[i];
    const tags = [
      el.hasAttribute("data-panel") ? ["panel", el.getAttribute("data-panel")] : null,
      el.hasAttribute("data-id") ? ["button", el.getAttribute("data-id")] : null,
      el.hasAttribute("data-input") ? [el.tagName === "TEXTAREA" ? "textArea" : "textInput", el.getAttribute("data-input")] : null,
      el.hasAttribute("data-textarea") ? ["textArea", el.getAttribute("data-textarea")] : null,
      el.hasAttribute("data-rich") ? ["richText", el.getAttribute("data-rich")] : null,
      el.hasAttribute("data-viewport") ? ["viewport", el.getAttribute("data-viewport")] :
        (el.hasAttribute("data-scene2d") ? ["viewport", el.id || "scene2dView"] :
         (el.hasAttribute("data-scene3d") ? ["viewport", el.id || "scene3dView"] : null)),
      el.hasAttribute("data-table") ? ["table", el.getAttribute("data-table")] : null,
      el.hasAttribute("data-checkbox") ? ["checkbox", el.getAttribute("data-checkbox")] : null,
      el.hasAttribute("data-radio") ? ["radio", el.getAttribute("data-radio")] : null,
      el.hasAttribute("data-select") ? ["select", el.getAttribute("data-select")] : null,
      el.hasAttribute("data-slider") ? ["slider", el.getAttribute("data-slider")] : null
    ].filter(Boolean);
    if (tags.length !== 1) return JSON.stringify({ error: "Element has multiple structural data-* tags at DOM index " + i });
    let [kind, id] = tags[0];
    if (kind === "panel" && !el.querySelector(SEL) && el.querySelector("b,strong,i,em,code,a")) {
      kind = "richText";
    }
    if (!id || !/^[A-Za-z_][A-Za-z0-9_.-]*$/.test(id)) return JSON.stringify({ error: "Invalid or empty node id: '" + id + "'" });
    if (seenIds.has(id)) return JSON.stringify({ error: "Duplicate node id: '" + id + "'" });
    seenIds.add(id);
    const zRaw = parseInt(getComputedStyle(el).zIndex, 10);
    items.push({ el, kind, id, domIdx: i, z: Number.isNaN(zRaw) ? 0 : zRaw });
  }
  items.sort((a, b) => (a.z !== b.z) ? (a.z - b.z) : (a.domIdx - b.domIdx));
  const titleEl = document.querySelector("title");
  const bodyCs = getComputedStyle(document.body);
  const images = [];
  const seenImgMap = new Map();
  const nodes = items.map((it, idx) => {
    const { el, kind, id } = it;
    el.setAttribute("data-ss-idx", String(idx));
    const cs = getComputedStyle(el);
    let parentClipId = "";
    let parentId = "";
    let hasLayoutParent = false;
    let p = el.parentElement;
    while (p && p !== document.body) {
      const pid = p.getAttribute("data-panel") || p.getAttribute("data-id") || p.getAttribute("data-input") || p.getAttribute("data-viewport") || p.getAttribute("data-textarea") || p.getAttribute("data-rich") || p.getAttribute("data-table");
      if (pid) {
        if (!parentId) {
          parentId = pid;
          hasLayoutParent = p.hasAttribute("data-layout");
        }
        const pcs = getComputedStyle(p);
        if (!parentClipId && (["hidden", "clip", "scroll", "auto"].includes(pcs.overflowX) || ["hidden", "clip", "scroll", "auto"].includes(pcs.overflowY))) {
          parentClipId = pid;
        }
      }
      p = p.parentElement;
    }
    const r = el.getBoundingClientRect();
    const uRect = ssUntransformRect(r, cs);
    let text = "";
    if (kind === "button" || kind === "checkbox" || kind === "radio") text = (el.getAttribute("data-label") || el.textContent || "").replace(/\s+/g, " ").trim();
    else if (kind === "panel" && !el.querySelector(SEL)) text = (el.textContent || "").replace(/\s+/g, " ").trim();
    else if (kind === "textInput" || kind === "textArea") text = el.value !== undefined ? el.value : (el.textContent || "");
    else if (kind === "select") { const opts = Array.from(el.querySelectorAll("option")); const sel = opts[el.selectedIndex >= 0 ? el.selectedIndex : 0]; text = sel ? (sel.textContent || "").trim() : ""; }
    const ovAttr = (el.getAttribute("data-overflow") || "").trim();
    const overflowPolicy = (ovAttr === "shrink" || ovAttr === "shrinkToFit") ? "shrinkToFit" : ((ovAttr === "clip" || ovAttr === "ellipsis") ? ovAttr : ((kind === "textInput" || kind === "textArea") ? "clip" : "ellipsis"));
    const vaAttr = (el.getAttribute("data-valign") || "").trim();
    const textVAlign = (vaAttr === "top" || vaAttr === "center") ? vaAttr : ((kind === "button" || kind === "textInput" || (cs.display.includes("flex") && cs.alignItems === "center")) ? "center" : "top");
    const phColor = (kind === "textInput" || kind === "textArea") ? ssParseRgba(getComputedStyle(el, "::placeholder").color, { r: 140, g: 153, b: 176, a: 255 }) : { r: 140, g: 153, b: 176, a: 255 };
    const out = {
      id, kind, zOrder: idx, parentClipId,
      baseRect: uRect,
      minW: (parseFloat(cs.minWidth) > 0) ? parseFloat(cs.minWidth) : 0,
      minH: (parseFloat(cs.minHeight) > 0) ? parseFloat(cs.minHeight) : 0,
      styleNormal: ssReadVisualStyle(el, probe),
      text,
      i18nKey: el.getAttribute("data-i18n") || "",
      placeholder: (kind === "textInput" || kind === "textArea") ? (el.getAttribute("placeholder") || "") : "",
      placeholderI18nKey: (kind === "textInput" || kind === "textArea") ? (el.getAttribute("data-i18n-placeholder") || "") : "",
      placeholderColor: phColor,
      overflowPolicy,
      minFontSize: Math.max(1, parseFloat(el.getAttribute("data-min-font-size") || "") || 10),
      textVAlign,
      cursor: cs.cursor === "pointer" ? "pointer" : (cs.cursor === "text" ? "text" : "default"),
      disabled: el.hasAttribute("disabled"),
      visible: !el.hasAttribute("hidden") && cs.display !== "none" && cs.visibility !== "hidden"
    };
    const vpOut = {
      rowHeight: Math.max(1, parseFloat(cs.getPropertyValue("--ss-row-height")) || 32),
      rowPaddingX: Math.max(0, parseFloat(cs.getPropertyValue("--ss-row-padding-x")) || 12),
      rowHoverColor: ssResolveCssColor(probe, cs.getPropertyValue("--ss-row-hover"), { r: 30, g: 38, b: 54, a: 255 }),
      rowSelectedColor: ssResolveCssColor(probe, cs.getPropertyValue("--ss-row-selected"), { r: 36, g: 52, b: 82, a: 255 }),
      scrollbarThumbColor: ssResolveCssColor(probe, cs.getPropertyValue("--ss-scrollbar-thumb"), { r: 140, g: 153, b: 176, a: 115 })
    };
    const trackColRaw = cs.getPropertyValue("--ss-scrollbar-track").trim();
    if (trackColRaw) vpOut.scrollbarTrackColor = ssResolveCssColor(probe, trackColRaw, { r: 0, g: 0, b: 0, a: 0 });
    const sbW = parseFloat(cs.getPropertyValue("--ss-scrollbar-width"));
    if (sbW > 0) vpOut.scrollbarWidth = sbW;
    const sbR = parseFloat(cs.getPropertyValue("--ss-scrollbar-radius"));
    if (sbR >= 0) vpOut.scrollbarRadius = sbR;
    if (kind === "viewport") {
      out.viewport = vpOut;
      const sc2 = ssExtractScene2D(el, cs, r, probe);
      if (sc2) out.scene2d = sc2;
      const sc3 = ssExtractScene3D(el, cs, probe);
      if (sc3) out.scene3d = sc3;
    }
    else if (kind === "table") out.table = ssExtractTableSpec(el, cs, probe);
    else if (kind === "checkbox" || kind === "radio" || kind === "select" || kind === "slider") {
      out.form = ssExtractFormSpec(el, kind, cs, probe);
      if (out.cursor === "default") out.cursor = "pointer";
    } else if (kind === "textArea") out.textArea = ssExtractTextAreaSpec(el, cs, probe);
    else if (kind === "richText") out.spans = ssCollectRichSpans(el, out.styleNormal.textColor);
    else {
      const b64 = ssExtractImageB64(el);
      if (b64) {
        const imgId = "img_" + id;
        if (!seenImgMap.has(imgId)) { seenImgMap.set(imgId, true); images.push({ id: imgId, mimeType: "image/png", dataBase64: b64 }); }
        out.imageId = imgId;
      }
      const svgOps = ssFlattenSvgShapes(el, r, SEL);
      if (svgOps.length > 0) out.svgPaths = svgOps;
    }
    if (parentId) out.parentId = parentId;
    const layOut = ssExtractContainerLayout(el, cs);
    if (layOut) out.layout = layOut;
    const fiOut = ssExtractFlexItem(el, cs, hasLayoutParent);
    if (fiOut) out.flexItem = fiOut;
    const bpsOut = ssCollectBreakpoints(el);
    if (bpsOut.length > 0) out.breakpoints = bpsOut;
    ssApplyP11AndP12(el, out, probe);
    return out;
  });
  const themeTokens = ssExtractThemeTokens(probe);
  const lightThemeTokens = ssExtractLightThemeTokens(probe, themeTokens);
  return JSON.stringify({
    screenId: (document.body.getAttribute("data-screen") || "").trim(),
    title: titleEl ? (titleEl.textContent || "").trim() : "",
    titleI18nKey: titleEl ? (titleEl.getAttribute("data-i18n") || "") : "",
    direction: document.documentElement.getAttribute("dir") === "rtl" ? "rtl" : "ltr",
    backgroundColor: ssParseRgba(bodyCs.backgroundColor, { r: 15, g: 19, b: 26, a: 255 }),
    fontFamily: (bodyCs.fontFamily || "Inter").trim() || "Inter",
    minWindowW: Math.max(1, parseFloat(bodyCs.minWidth) || 320),
    minWindowH: Math.max(1, parseFloat(bodyCs.minHeight) || 240),
    images,
    ...(themeTokens ? { themeTokens } : {}),
    ...(lightThemeTokens ? { lightThemeTokens } : {}),
    nodes
  });
})()
"""

  SampleR2RectsJs* = "(() => {\n" & P8JsHelpers & """
  const els = Array.from(document.querySelectorAll("[data-ss-idx]")), out = new Array(els.length);
  for (const el of els) {
    const idx = parseInt(el.getAttribute("data-ss-idx"), 10);
    out[idx] = ssUntransformRect(el.getBoundingClientRect(), getComputedStyle(el));
  }
  return JSON.stringify(out);
})()
"""

proc sampleStyleForIdxJs*(idx: int): string =
  result = "(() => {\n" & SharedJsHelpers & fmt"""
  const el = document.querySelector('[data-ss-idx="{idx}"]');
  if (!el) return JSON.stringify(null);
  return JSON.stringify(ssReadVisualStyle(el, ssEnsureProbe()));
}})()
"""
