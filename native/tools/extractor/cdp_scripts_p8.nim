## Phase 8 (IR v2.0.0) Chrome DevTools JS extractors for transitions, @keyframes, transforms, and overlays.
## Imported cleanly by tools/extractor/cdp_scripts.nim (zero circular dependencies).

const
  P8JsHelpers* = r"""
function ssParseBezier(raw) {
  const r = (raw || "ease").trim().toLowerCase();
  if (r === "linear") return { x1: 0, y1: 0, x2: 1, y2: 1 };
  if (r === "ease") return { x1: 0.25, y1: 0.1, x2: 0.25, y2: 1 };
  if (r === "ease-in") return { x1: 0.42, y1: 0, x2: 1, y2: 1 };
  if (r === "ease-out") return { x1: 0, y1: 0, x2: 0.58, y2: 1 };
  if (r === "ease-in-out") return { x1: 0.42, y1: 0, x2: 0.58, y2: 1 };
  const m = r.match(/^cubic-bezier\(\s*([\d.-]+)\s*,\s*([\d.-]+)\s*,\s*([\d.-]+)\s*,\s*([\d.-]+)\s*\)$/);
  if (!m) return { x1: 0.25, y1: 0.1, x2: 0.25, y2: 1 };
  return {
    x1: Math.max(0, Math.min(1, parseFloat(m[1]) || 0)),
    y1: parseFloat(m[2]) || 0,
    x2: Math.max(0, Math.min(1, parseFloat(m[3]) || 0)),
    y2: parseFloat(m[4]) || 1
  };
}

function ssParseTimeSec(raw) {
  const s = (raw || "0s").trim().toLowerCase();
  if (s.endsWith("ms")) return Math.max(0, (parseFloat(s) || 0) / 1000.0);
  if (s.endsWith("s")) return Math.max(0, parseFloat(s) || 0);
  return Math.max(0, parseFloat(s) || 0);
}

function ssParseMatrixTransform(raw) {
  if (!raw || raw === "none") {
    return { hasTransform: false, translateX: 0, translateY: 0, scaleX: 1, scaleY: 1 };
  }
  const m2 = raw.match(/^matrix\(([^)]+)\)$/);
  if (m2) {
    const p = m2[1].split(",").map((v) => parseFloat(v.trim()) || 0);
    if (p.length >= 6) {
      const sx = (p[0] < 0 ? -1 : 1) * Math.hypot(p[0], p[1]);
      const sy = (p[3] < 0 ? -1 : 1) * Math.hypot(p[2], p[3]);
      return { hasTransform: true, translateX: p[4], translateY: p[5], scaleX: sx, scaleY: sy };
    }
  }
  const m3 = raw.match(/^matrix3d\(([^)]+)\)$/);
  if (m3) {
    const p = m3[1].split(",").map((v) => parseFloat(v.trim()) || 0);
    if (p.length >= 16) {
      return { hasTransform: true, translateX: p[12], translateY: p[13], scaleX: p[0], scaleY: p[5] };
    }
  }
  return { hasTransform: false, translateX: 0, translateY: 0, scaleX: 1, scaleY: 1 };
}

function ssUntransformRect(r, cs) {
  const tr = ssParseMatrixTransform(cs.transform);
  if (!tr.hasTransform || Math.abs(tr.scaleX) < 0.001 || Math.abs(tr.scaleY) < 0.001) {
    return { x: r.left, y: r.top, w: r.width, h: r.height };
  }
  const uw = r.width / Math.abs(tr.scaleX);
  const uh = r.height / Math.abs(tr.scaleY);
  const cx = r.left + r.width * 0.5 - tr.translateX;
  const cy = r.top + r.height * 0.5 - tr.translateY;
  return { x: cx - uw * 0.5, y: cy - uh * 0.5, w: uw, h: uh };
}

function ssParseTransformDecl(raw) {
  let tx = 0, ty = 0, sx = 1, sy = 1, any = false;
  if (!raw || raw === "none") return { hasTransform: false, translateX: 0, translateY: 0, scaleX: 1, scaleY: 1 };
  const fnRe = /(translateX|translateY|translate|scaleX|scaleY|scale)\(([^)]+)\)/gi;
  let m;
  while ((m = fnRe.exec(raw)) !== null) {
    any = true;
    const fn = m[1].toLowerCase();
    const args = m[2].split(",").map((s) => parseFloat(s.trim()) || 0);
    if (fn === "translatex") tx += args[0] || 0;
    else if (fn === "translatey") ty += args[0] || 0;
    else if (fn === "translate") { tx += args[0] || 0; ty += args[1] || 0; }
    else if (fn === "scalex") sx *= (args[0] ?? 1);
    else if (fn === "scaley") sy *= (args[0] ?? 1);
    else if (fn === "scale") { sx *= (args[0] ?? 1); sy *= (args.length > 1 ? args[1] : (args[0] ?? 1)); }
  }
  return { hasTransform: any, translateX: tx, translateY: ty, scaleX: sx, scaleY: sy };
}

function ssNormalizeTransProp(raw) {
  const p = (raw || "").trim().toLowerCase();
  if (p === "all") return "all";
  if (p === "background-color" || p === "background") return "background-color";
  if (p === "border-color" || p === "border-top-color") return "border-color";
  if (p === "color") return "color";
  if (p === "opacity") return "opacity";
  if (p === "transform") return "transform";
  if (p === "border-radius" || p === "border-top-left-radius") return "border-radius";
  if (p === "box-shadow") return "box-shadow";
  return null;
}

function ssReadTransitions(cs) {
  const props = ssSplitTopLevel(cs.transitionProperty || "all", ",");
  const durs = ssSplitTopLevel(cs.transitionDuration || "0s", ",");
  const dels = ssSplitTopLevel(cs.transitionDelay || "0s", ",");
  const tims = ssSplitTopLevel(cs.transitionTimingFunction || "ease", ",");
  const out = [];
  const seen = new Set();
  for (let i = 0; i < props.length; i++) {
    const mapped = ssNormalizeTransProp(props[i]);
    if (!mapped || seen.has(mapped)) continue;
    const dur = ssParseTimeSec(durs[i % Math.max(1, durs.length)]);
    const del = ssParseTimeSec(dels[i % Math.max(1, dels.length)]);
    if (dur <= 0 && del <= 0) continue;
    seen.add(mapped);
    out.push({
      property: mapped,
      durationSec: dur,
      delaySec: del,
      timing: ssParseBezier(tims[i % Math.max(1, tims.length)])
    });
  }
  return out;
}

function ssReadAnimationSpec(cs) {
  const name = ssSplitTopLevel(cs.animationName || "none", ",")[0];
  if (!name || name === "none") return null;
  const dur = ssParseTimeSec(ssSplitTopLevel(cs.animationDuration || "0s", ",")[0]);
  if (dur <= 0) return null;
  const del = ssParseTimeSec(ssSplitTopLevel(cs.animationDelay || "0s", ",")[0]);
  const itRaw = (ssSplitTopLevel(cs.animationIterationCount || "1", ",")[0] || "1").toLowerCase();
  const iter = (itRaw === "infinite") ? -1.0 : Math.max(0, parseFloat(itRaw) || 1);
  const dir = (ssSplitTopLevel(cs.animationDirection || "normal", ",")[0] || "normal").toLowerCase();
  const fill = (ssSplitTopLevel(cs.animationFillMode || "none", ",")[0] || "none").toLowerCase();
  const tim = ssParseBezier(ssSplitTopLevel(cs.animationTimingFunction || "ease", ",")[0]);
  const play = (ssSplitTopLevel(cs.animationPlayState || "running", ",")[0] || "running").toLowerCase();
  return {
    name, durationSec: dur, delaySec: del, iterationCount: iter,
    direction: ["normal", "reverse", "alternate", "alternate-reverse"].includes(dir) ? dir : "normal",
    fillMode: ["none", "forwards", "backwards", "both"].includes(fill) ? fill : "none",
    timing: tim, paused: play === "paused"
  };
}

function ssCollectKeyframes(probe) {
  const map = new Map();
  function walkRules(rules) {
    if (!rules) return;
    for (const r of rules) {
      if (r.type === 7 && r.name) {
        const stops = [];
        for (const kr of r.cssRules || []) {
          for (const tk of (kr.keyText || "").split(",")) {
            const s = tk.trim().toLowerCase();
            let off = 0;
            if (s === "to") off = 1;
            else if (s !== "from") off = Math.max(0, Math.min(1, (parseFloat(s) || 0) / 100.0));
            const st = { offset: off };
            if (kr.style.backgroundColor) st.bgColor = ssResolveCssColor(probe, kr.style.backgroundColor, { r: 0, g: 0, b: 0, a: 0 });
            if (kr.style.borderColor) st.borderColor = ssResolveCssColor(probe, kr.style.borderColor, { r: 0, g: 0, b: 0, a: 0 });
            if (kr.style.color) st.textColor = ssResolveCssColor(probe, kr.style.color, { r: 255, g: 255, b: 255, a: 255 });
            if (kr.style.opacity !== "") st.opacity = Math.max(0, Math.min(1, parseFloat(kr.style.opacity) || 0));
            if (kr.style.borderRadius) st.radius = Math.max(0, parseFloat(kr.style.borderRadius) || 0);
            if (kr.style.transform && kr.style.transform !== "none") {
              const td = ssParseTransformDecl(kr.style.transform);
              st.transform = { translateX: td.translateX, translateY: td.translateY, scaleX: td.scaleX, scaleY: td.scaleY };
            }
            stops.push(st);
          }
        }
        stops.sort((a, b) => a.offset - b.offset);
        if (stops.length > 0) map.set(r.name, { name: r.name, stops });
      } else if (r.type === 4 && r.cssRules) {
        walkRules(r.cssRules);
      }
    }
  }
  for (const sheet of Array.from(document.styleSheets)) {
    try { walkRules(sheet.cssRules); } catch (e) {}
  }
  return Array.from(map.values());
}

function ssExtractOverlay(el, cs, r, probe) {
  const kind = (el.getAttribute("data-overlay") || "").trim().toLowerCase();
  if (!["modal", "drawer", "popover", "tooltip"].includes(kind)) return null;
  const openT = ssParseMatrixTransform(cs.transform);
  el.setAttribute("data-overlay-state", "closed");
  const closedRaw = getComputedStyle(el).transform;
  el.removeAttribute("data-overlay-state");
  let closedT = ssParseMatrixTransform(closedRaw);
  const changed = Math.abs(closedT.translateX - openT.translateX) > 0.5 ||
    Math.abs(closedT.translateY - openT.translateY) > 0.5 ||
    Math.abs(closedT.scaleX - openT.scaleX) > 0.005 || Math.abs(closedT.scaleY - openT.scaleY) > 0.005;
  if (!changed) {
    if (kind === "drawer") {
      const dx = (r.left + r.width * 0.5 < window.innerWidth * 0.5) ? -Math.max(40, r.width) : Math.max(40, r.width);
      closedT = { translateX: dx, translateY: 0, scaleX: 1, scaleY: 1 };
    } else if (kind === "modal") {
      closedT = { translateX: 0, translateY: -12, scaleX: 0.96, scaleY: 0.96 };
    } else {
      closedT = { translateX: 0, translateY: -6, scaleX: 0.98, scaleY: 0.98 };
    }
  }
  const defBackdrop = kind === "modal" ? { r: 0, g: 0, b: 0, a: 140 }
    : (kind === "drawer" ? { r: 0, g: 0, b: 0, a: 90 } : { r: 0, g: 0, b: 0, a: 0 });
  const bdRaw = cs.getPropertyValue("--ss-backdrop-color").trim();
  const outAttr = el.getAttribute("data-close-outside");
  const escAttr = el.getAttribute("data-close-esc");
  const trapAttr = el.getAttribute("data-trap-focus");
  return {
    kind,
    triggerId: el.getAttribute("data-overlay-trigger") || "",
    closeOnClickOutside: outAttr !== null ? outAttr !== "false" : (kind !== "tooltip"),
    closeOnEsc: escAttr !== null ? escAttr !== "false" : (kind !== "tooltip"),
    trapFocus: trapAttr !== null ? trapAttr === "true" : (kind === "modal"),
    backdropColor: bdRaw ? ssResolveCssColor(probe, bdRaw, defBackdrop) : defBackdrop,
    openTransform: { translateX: openT.translateX, translateY: openT.translateY, scaleX: openT.scaleX, scaleY: openT.scaleY },
    closedTransform: { translateX: closedT.translateX, translateY: closedT.translateY, scaleX: closedT.scaleX, scaleY: closedT.scaleY }
  };
}
"""
