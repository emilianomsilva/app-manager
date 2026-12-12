## Phase 10 (IR v2.0.0) Chrome DevTools JS extractors for runtime Flexbox, Grid, and @media breakpoints.
## Imported cleanly by tools/extractor/cdp_scripts.nim.

const
  P10JsHelpers* = r"""
function ssParseTrackList(raw) {
  if (!raw || raw === "none") return [];
  const expanded = raw.replace(/repeat\(\s*(\d+)\s*,\s*([^)]+)\)/gi, (_, n, inner) => {
    const cnt = Math.max(1, Math.min(24, parseInt(n, 10) || 1));
    return Array(cnt).fill(inner.trim()).join(" ");
  });
  const out = [];
  for (const tk of expanded.trim().split(/\s+/)) {
    if (!tk) continue;
    if (tk === "auto") out.push({ kind: "auto", value: 0 });
    else if (tk.endsWith("fr")) out.push({ kind: "fr", value: Math.max(0, parseFloat(tk) || 1) });
    else if (tk.endsWith("%")) out.push({ kind: "percent", value: Math.max(0, parseFloat(tk) || 0) });
    else if (!Number.isNaN(parseFloat(tk))) out.push({ kind: "px", value: Math.max(0, parseFloat(tk) || 0) });
  }
  return out;
}

function ssFindMatchedGridExpr(el) {
  let expr = el.getAttribute("data-grid-cols") || "";
  for (const sheet of Array.from(document.styleSheets)) {
    try {
      for (const r of Array.from(sheet.cssRules || [])) {
        if (r.type === 1 && el.matches(r.selectorText) && r.style.gridTemplateColumns) {
          expr = r.style.gridTemplateColumns;
        }
      }
    } catch (e) {}
  }
  return expr;
}

function ssNormJustify(raw) {
  const s = (raw || "flex-start").trim().toLowerCase();
  if (s === "end" || s === "flex-end" || s === "right") return "flex-end";
  if (s === "center") return "center";
  if (s === "space-between") return "space-between";
  if (s === "space-around") return "space-around";
  if (s === "space-evenly") return "space-evenly";
  return "flex-start";
}

function ssNormAlign(raw) {
  const s = (raw || "stretch").trim().toLowerCase();
  if (s === "flex-start" || s === "start") return "flex-start";
  if (s === "flex-end" || s === "end") return "flex-end";
  if (s === "center") return "center";
  return "stretch";
}

function ssParseSpan(raw) {
  if (!raw) return 1;
  const m = String(raw).match(/span\s+(\d+)/i);
  return m ? Math.max(1, parseInt(m[1], 10) || 1) : 1;
}

function ssExtractContainerLayout(el, cs) {
  const attr = (el.getAttribute("data-layout") || "").trim().toLowerCase();
  if (attr !== "flex" && attr !== "grid") return null;
  const fd = (cs.flexDirection || "row").toLowerCase();
  const fwRaw = (cs.flexWrap || "nowrap").trim().toLowerCase();
  const fw = (fwRaw === "wrap" || fwRaw === "wrap-reverse") ? "wrap" : "nowrap";
  const rg = Math.max(0, parseFloat(cs.rowGap) || 0);
  const cg = Math.max(0, parseFloat(cs.columnGap) || 0);
  const autoHAttr = el.getAttribute("data-auto-height");
  const autoHeight = autoHAttr !== null ? (autoHAttr !== "false") : (fd === "column" || fw === "wrap" || attr === "grid");
  const out = {
    mode: attr,
    flexDirection: ["row", "row-reverse", "column", "column-reverse"].includes(fd) ? fd : "row",
    flexWrap: fw,
    justifyContent: ssNormJustify(cs.justifyContent),
    alignItems: ssNormAlign(cs.alignItems),
    rowGap: rg,
    columnGap: cg,
    autoHeight
  };
  if (attr === "grid") {
    const expr = ssFindMatchedGridExpr(el) || cs.gridTemplateColumns;
    out.gridCols = ssParseTrackList(expr);
  }
  return out;
}

function ssExtractFlexItem(el, cs, hasLayoutParent) {
  const hasExplicit = el.hasAttribute("data-flex-grow") || el.hasAttribute("data-col-span") || el.hasAttribute("data-row-span");
  if (!hasLayoutParent && !hasExplicit) return null;
  const basisRaw = (cs.flexBasis || "auto").trim().toLowerCase();
  const basis = (basisRaw === "auto" || basisRaw === "content") ? -1 : (parseFloat(basisRaw) ?? -1);
  const colSpanAttr = parseInt(el.getAttribute("data-col-span") || "0", 10);
  const rowSpanAttr = parseInt(el.getAttribute("data-row-span") || "0", 10);
  return {
    grow: Math.max(0, parseFloat(el.getAttribute("data-flex-grow") || cs.flexGrow) || 0),
    shrink: Math.max(0, cs.flexShrink !== "" ? (parseFloat(cs.flexShrink) ?? 1) : 1),
    basis: Number.isNaN(basis) ? -1 : basis,
    minW: Math.max(0, parseFloat(cs.minWidth) || 0),
    minH: Math.max(0, parseFloat(cs.minHeight) || 0),
    maxW: (cs.maxWidth && cs.maxWidth !== "none") ? Math.max(0, parseFloat(cs.maxWidth) || 0) : 0,
    maxH: (cs.maxHeight && cs.maxHeight !== "none") ? Math.max(0, parseFloat(cs.maxHeight) || 0) : 0,
    order: parseInt(cs.order, 10) || 0,
    colSpan: colSpanAttr > 0 ? colSpanAttr : Math.max(ssParseSpan(cs.gridColumnEnd), ssParseSpan(cs.gridColumnStart)),
    rowSpan: rowSpanAttr > 0 ? rowSpanAttr : Math.max(ssParseSpan(cs.gridRowEnd), ssParseSpan(cs.gridRowStart))
  };
}

function ssCollectBreakpoints(el) {
  const bps = [];
  for (const sheet of Array.from(document.styleSheets)) {
    try {
      for (const r of Array.from(sheet.cssRules || [])) {
        if (r.type !== 4) continue;
        const cond = (r.conditionText || r.media?.mediaText || "").toLowerCase();
        const maxWm = cond.match(/max-width\s*:\s*([\d.]+)px/);
        const minWm = cond.match(/min-width\s*:\s*([\d.]+)px/);
        const maxHm = cond.match(/max-height\s*:\s*([\d.]+)px/);
        const minHm = cond.match(/min-height\s*:\s*([\d.]+)px/);
        if (!maxWm && !minWm && !maxHm && !minHm) continue;
        for (const sr of Array.from(r.cssRules || [])) {
          if (sr.type !== 1 || !el.matches(sr.selectorText)) continue;
          const st = sr.style;
          const ov = {};
          if (maxWm) ov.maxWidth = parseFloat(maxWm[1]);
          if (minWm) ov.minWidth = parseFloat(minWm[1]);
          if (maxHm) ov.maxHeight = parseFloat(maxHm[1]);
          if (minHm) ov.minHeight = parseFloat(minHm[1]);
          let any = false;
          if (st.display) { ov.visible = st.display.toLowerCase() !== "none"; any = true; }
          if (st.flexDirection) { ov.flexDirection = st.flexDirection.toLowerCase(); any = true; }
          if (st.flexWrap) {
            const wRaw = st.flexWrap.trim().toLowerCase();
            ov.flexWrap = (wRaw === "wrap" || wRaw === "wrap-reverse") ? "wrap" : "nowrap";
            any = true;
          }
          if (st.rowGap || st.gap) { ov.rowGap = Math.max(0, parseFloat(st.rowGap || st.gap) || 0); any = true; }
          if (st.columnGap || st.gap) { ov.columnGap = Math.max(0, parseFloat(st.columnGap || st.gap) || 0); any = true; }
          if (st.flexBasis) {
            const fb = st.flexBasis.trim().toLowerCase();
            ov.basis = (fb === "auto") ? -1 : (parseFloat(fb) || 0); any = true;
          }
          if (st.flexGrow !== "") { ov.grow = Math.max(0, parseFloat(st.flexGrow) || 0); any = true; }
          if (st.gridTemplateColumns) {
            const gt = ssParseTrackList(st.gridTemplateColumns);
            if (gt.length > 0) { ov.gridCols = gt; any = true; }
          }
          if (any) bps.push(ov);
        }
      }
    } catch (e) {}
  }
  return bps;
}
"""
