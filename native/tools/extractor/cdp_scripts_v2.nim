## Phase 7 (IR v2.0.0) Chrome DevTools JS extractors for rich visuals & media.
## Extracts box-shadow, gradients, asymmetric borders/radii, <img>, and <svg>.

const
  V2JsHelpers* = r"""
function ssSplitTopLevel(str, delim) {
  const out = [];
  let depth = 0, cur = "";
  for (let i = 0; i < str.length; i++) {
    const ch = str[i];
    if (ch === "(") depth++;
    else if (ch === ")" && depth > 0) depth--;
    if (ch === delim && depth === 0) {
      if (cur.trim()) out.push(cur.trim());
      cur = "";
    } else {
      cur += ch;
    }
  }
  if (cur.trim()) out.push(cur.trim());
  return out;
}

function ssParseShadow(raw) {
  if (!raw || raw === "none") return null;
  const first = ssSplitTopLevel(raw, ",")[0];
  if (!first) return null;
  const colorMatch = first.match(/rgba?\([^)]+\)/i);
  const col = colorMatch ? ssParseRgba(colorMatch[0], { r: 0, g: 0, b: 0, a: 0 }) : { r: 0, g: 0, b: 0, a: 128 };
  const stripped = first.replace(/rgba?\([^)]+\)/gi, " ").trim();
  const inset = /\binset\b/i.test(stripped);
  const nums = (stripped.replace(/\binset\b/gi, "").match(/-?[\d.]+(?:px)?/g) || []).map((v) => parseFloat(v) || 0);
  return {
    offsetX: nums[0] || 0,
    offsetY: nums[1] || 0,
    blurRadius: Math.max(0, nums[2] || 0),
    spreadRadius: nums[3] || 0,
    color: col,
    inset
  };
}

function ssParseGradient(rawBgImg) {
  if (!rawBgImg || rawBgImg === "none") return null;
  const firstLayer = ssSplitTopLevel(rawBgImg, ",")[0];
  if (!firstLayer) return null;
  const linMatch = firstLayer.match(/^linear-gradient\((.*)\)$/i);
  const radMatch = firstLayer.match(/^radial-gradient\((.*)\)$/i);
  if (!linMatch && !radMatch) return null;
  const isLinear = !!linMatch;
  const body = (linMatch ? linMatch[1] : radMatch[1]).trim();
  const parts = ssSplitTopLevel(body, ",");
  let angleDeg = 180.0;
  let cx = 0.5, cy = 0.5;
  let stopStartIdx = 0;
  if (parts.length > 0) {
    const p0 = parts[0].trim().toLowerCase();
    if (isLinear) {
      if (p0.endsWith("deg")) { angleDeg = parseFloat(p0) || 180; stopStartIdx = 1; }
      else if (p0.startsWith("to ")) {
        stopStartIdx = 1;
        if (p0 === "to top") angleDeg = 0;
        else if (p0 === "to right") angleDeg = 90;
        else if (p0 === "to bottom") angleDeg = 180;
        else if (p0 === "to left") angleDeg = 270;
        else if (p0.includes("top") && p0.includes("right")) angleDeg = 45;
        else if (p0.includes("bottom") && p0.includes("right")) angleDeg = 135;
        else if (p0.includes("bottom") && p0.includes("left")) angleDeg = 225;
        else if (p0.includes("top") && p0.includes("left")) angleDeg = 315;
      }
    } else if (!p0.startsWith("rgb") && !p0.startsWith("#")) {
      stopStartIdx = 1;
    }
  }
  const rawStops = parts.slice(stopStartIdx);
  if (rawStops.length < 2) return null;
  const parsed = rawStops.map((st, idx) => {
    const cm = st.match(/rgba?\([^)]+\)/i);
    const col = cm ? ssParseRgba(cm[0], { r: 0, g: 0, b: 0, a: 255 }) : { r: 0, g: 0, b: 0, a: 255 };
    const rest = st.replace(/rgba?\([^)]+\)/gi, " ").trim();
    let offset = null;
    if (rest.endsWith("%")) offset = Math.max(0, Math.min(1, parseFloat(rest) / 100.0));
    else if (rest.length > 0 && !Number.isNaN(parseFloat(rest))) offset = Math.max(0, Math.min(1, parseFloat(rest)));
    return { offset, color: col, idx };
  });
  if (parsed[0].offset === null) parsed[0].offset = 0.0;
  if (parsed[parsed.length - 1].offset === null) parsed[parsed.length - 1].offset = 1.0;
  for (let i = 1; i < parsed.length - 1; i++) {
    if (parsed[i].offset === null) parsed[i].offset = i / (parsed.length - 1);
  }
  return {
    kind: isLinear ? "linear" : "radial",
    angleDeg,
    cx,
    cy,
    stops: parsed.map((s) => ({ offset: s.offset, color: s.color }))
  };
}

function ssExtractImageB64(el) {
  if (el.tagName !== "IMG") return null;
  if (!el.complete || el.naturalWidth <= 0 || el.naturalHeight <= 0) return null;
  try {
    const c = document.createElement("canvas");
    c.width = el.naturalWidth;
    c.height = el.naturalHeight;
    const ctx = c.getContext("2d");
    ctx.drawImage(el, 0, 0);
    const url = c.toDataURL("image/png");
    const comma = url.indexOf(",");
    return comma >= 0 ? url.slice(comma + 1) : null;
  } catch (e) {
    return null;
  }
}

function ssFlattenSvgShapes(el, nodeRect, sel) {
  const svgs = Array.from(el.querySelectorAll("svg"));
  if (svgs.length === 0 || nodeRect.width <= 0 || nodeRect.height <= 0) return [];
  const ops = [];
  for (const svg of svgs) {
    const owner = svg.closest(sel);
    if (owner !== el) continue;
    const shapes = Array.from(svg.querySelectorAll("path,rect,circle,ellipse,line,polyline,polygon"));
    for (const sh of shapes) {
      if (typeof sh.getTotalLength !== "function") continue;
      const cs = getComputedStyle(sh);
      if (cs.display === "none" || cs.visibility === "hidden") continue;
      const total = sh.getTotalLength();
      if (!(total > 0)) continue;
      const ctm = sh.getScreenCTM();
      if (!ctm) continue;
      const tag = sh.tagName.toLowerCase();
      const closed = (tag === "rect" || tag === "circle" || tag === "ellipse" || tag === "polygon") ||
        (tag === "path" && /z/i.test(sh.getAttribute("d") || ""));
      const steps = Math.max(8, Math.min(48, Math.ceil(total / 4)));
      const pts = [];
      for (let s = 0; s <= steps; s++) {
        const pt = sh.getPointAtLength((s / steps) * total);
        const sx = ctm.a * pt.x + ctm.c * pt.y + ctm.e;
        const sy = ctm.b * pt.x + ctm.d * pt.y + ctm.f;
        pts.push((sx - nodeRect.left) / nodeRect.width);
        pts.push((sy - nodeRect.top) / nodeRect.height);
      }
      const fill = cs.fill === "none" ? { r: 0, g: 0, b: 0, a: 0 } : ssParseRgba(cs.fill, { r: 0, g: 0, b: 0, a: 0 });
      const stroke = cs.stroke === "none" ? { r: 0, g: 0, b: 0, a: 0 } : ssParseRgba(cs.stroke, { r: 0, g: 0, b: 0, a: 0 });
      const sw = stroke.a > 0 ? Math.max(0, parseFloat(cs.strokeWidth) || 1) : 0;
      if (fill.a > 0 || (stroke.a > 0 && sw > 0)) {
        ops.push({ points: pts, closed, fillColor: fill, strokeColor: stroke, strokeWidth: sw });
      }
    }
  }
  return ops;
}

function ssCollectRichSpans(el, baseColor) {
  const spans = [];
  function walk(node, inh) {
    if (node.nodeType === 3) {
      const txt = (node.textContent || "").replace(/[ \t\r\n]+/g, " ");
      if (txt.length > 0 && (spans.length > 0 || txt.trim().length > 0)) {
        spans.push({
          text: txt, bold: inh.bold, italic: inh.italic, code: inh.code,
          underline: inh.underline, href: inh.href,
          ...(inh.hasColor ? { color: inh.color } : {}),
          ...(inh.hasBg ? { bgColor: inh.bgColor } : {})
        });
      }
      return;
    }
    if (node.nodeType !== 1) return;
    const tag = node.tagName.toLowerCase();
    if (tag === "br") { spans.push({ text: "\n" }); return; }
    const cs = getComputedStyle(node);
    const col = ssParseRgba(cs.color, baseColor);
    const bg = ssParseRgba(cs.backgroundColor, { r: 0, g: 0, b: 0, a: 0 });
    const next = {
      bold: inh.bold || tag === "b" || tag === "strong" || (parseInt(cs.fontWeight, 10) || 400) >= 600,
      italic: inh.italic || tag === "i" || tag === "em" || cs.fontStyle === "italic",
      code: inh.code || tag === "code",
      underline: inh.underline || tag === "a" || (cs.textDecorationLine || "").includes("underline"),
      href: tag === "a" ? (node.getAttribute("href") || inh.href || "#") : inh.href,
      hasColor: true, color: col,
      hasBg: bg.a > 0, bgColor: bg
    };
    for (const ch of node.childNodes) walk(ch, next);
  }
  walk(el, { bold: false, italic: false, code: false, underline: false, href: "", hasColor: false, color: baseColor, hasBg: false, bgColor: { r: 0, g: 0, b: 0, a: 0 } });
  return spans;
}

function ssExtractTextAreaSpec(el, cs, probe) {
  const lnAttr = el.getAttribute("data-line-numbers");
  const wwAttr = el.getAttribute("data-word-wrap");
  const gw = parseFloat(cs.getPropertyValue("--ss-gutter-width"));
  return {
    showLineNumbers: lnAttr !== null ? lnAttr !== "false" : true,
    wordWrap: wwAttr !== null ? wwAttr !== "false" : (cs.whiteSpace !== "pre" && cs.whiteSpace !== "nowrap"),
    gutterWidth: gw >= 0 ? gw : 36,
    lineNumberBgColor: ssResolveCssColor(probe, cs.getPropertyValue("--ss-gutter-bg"), { r: 14, g: 18, b: 26, a: 255 }),
    lineNumberColor: ssResolveCssColor(probe, cs.getPropertyValue("--ss-gutter-color"), { r: 110, g: 125, b: 150, a: 255 })
  };
}
"""
