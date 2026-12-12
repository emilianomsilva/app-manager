## Browser-side JavaScript extractors for Light Theme Tokens + Declarative 2D/3D Scenes.
## Imported cleanly by tools/extractor/cdp_scripts.nim.

const
  SceneJsHelpers* = r"""
function ssParseNumAttr(el, name, def) {
  const raw = el.getAttribute(name);
  if (raw === null || raw.trim() === "") return def;
  const v = parseFloat(raw);
  return Number.isNaN(v) ? def : v;
}

function ssResolveScenePayload(raw) {
  if (!raw) return null;
  const t = raw.trim();
  if (!t) return null;
  if (t.startsWith("{")) {
    try { return JSON.parse(t); } catch (e) { return null; }
  }
  if (t.startsWith("#")) {
    const sc = document.getElementById(t.slice(1));
    if (sc && sc.textContent) {
      try { return JSON.parse(sc.textContent); } catch (e) { return null; }
    }
  }
  return null;
}

function ssDomSpriteNode(el, probe) {
  const ch = Array.from(el.children).filter(c => c.tagName && c.tagName.toLowerCase() === "ss-sprite")
                  .map(c => ssDomSpriteNode(c, probe));
  const ptsRaw = (el.getAttribute("points") || "").trim();
  const pts = ptsRaw ? ptsRaw.split(/[\s,]+/).map(Number).filter(n => !Number.isNaN(n)) : [];
  const out = {
    id: (el.getAttribute("id") || "").trim(),
    kind: (el.getAttribute("kind") || "container").trim(),
    visible: el.getAttribute("visible") !== "false",
    x: ssParseNumAttr(el, "x", 0), y: ssParseNumAttr(el, "y", 0),
    scaleX: ssParseNumAttr(el, "scale-x", 1), scaleY: ssParseNumAttr(el, "scale-y", 1),
    rotationRad: ssParseNumAttr(el, "rotation", 0),
    anchorX: ssParseNumAttr(el, "anchor-x", 0), anchorY: ssParseNumAttr(el, "anchor-y", 0),
    width: ssParseNumAttr(el, "width", 0), height: ssParseNumAttr(el, "height", 0),
    alpha: ssParseNumAttr(el, "alpha", 1),
    color: ssResolveCssColor(probe, el.getAttribute("color") || "#10b981", { r: 16, g: 185, b: 129, a: 255 }),
    strokeColor: ssResolveCssColor(probe, el.getAttribute("stroke") || "transparent", { r: 0, g: 0, b: 0, a: 0 }),
    strokeWidth: ssParseNumAttr(el, "stroke-width", 0),
    cornerRadius: ssParseNumAttr(el, "radius", 0),
    imageId: (el.getAttribute("image-id") || "").trim(),
    zIndex: Math.round(ssParseNumAttr(el, "z-index", 0)),
    blend: (el.getAttribute("blend") || "normal").trim()
  };
  if (pts.length > 0) out.points = pts;
  if (ch.length > 0) out.children = ch;
  const imgSrc = (el.getAttribute("src") || "").trim();
  if (imgSrc) out.imageSrc = imgSrc;
  return out;
}

function ssExtractScene2D(el, cs, r, probe) {
  const fromJson = ssResolveScenePayload(el.getAttribute("data-scene2d"));
  if (fromJson && typeof fromJson === "object") return fromJson;
  const rootEls = Array.from(el.children).filter(c => c.tagName && c.tagName.toLowerCase() === "ss-sprite");
  if (!el.hasAttribute("data-scene2d") && rootEls.length === 0) return null;
  const bg = ssParseRgba(cs.backgroundColor, { r: 8, g: 13, b: 24, a: 255 });
  const root = rootEls.length === 1 ? ssDomSpriteNode(rootEls[0], probe) : {
    id: el.id + "_stage", kind: "container", visible: true, scaleX: 1, scaleY: 1, alpha: 1, children: rootEls.map(c => ssDomSpriteNode(c, probe))
  };
  return {
    width: Math.max(1, r.width), height: Math.max(1, r.height),
    clearColor: { r: bg.r, g: bg.g, b: bg.b, a: 0 },
    cameraX: ssParseNumAttr(el, "data-cam-x", 0), cameraY: ssParseNumAttr(el, "data-cam-y", 0),
    cameraZoom: ssParseNumAttr(el, "data-cam-zoom", 1), cameraRotRad: 0,
    root
  };
}

function ssDomMeshNode(el, probe) {
  const ch = Array.from(el.children).filter(c => c.tagName && c.tagName.toLowerCase() === "ss-mesh")
                  .map(c => ssDomMeshNode(c, probe));
  const out = {
    id: (el.getAttribute("id") || "").trim(),
    visible: el.getAttribute("visible") !== "false",
    geometry: (el.getAttribute("geometry") || "box").trim(),
    px: ssParseNumAttr(el, "px", 0), py: ssParseNumAttr(el, "py", 0), pz: ssParseNumAttr(el, "pz", 0),
    rx: ssParseNumAttr(el, "rx", 0), ry: ssParseNumAttr(el, "ry", 0), rz: ssParseNumAttr(el, "rz", 0),
    sx: ssParseNumAttr(el, "sx", 1), sy: ssParseNumAttr(el, "sy", 1), sz: ssParseNumAttr(el, "sz", 1),
    material: {
      baseColor: ssResolveCssColor(probe, el.getAttribute("color") || "#10b981", { r: 16, g: 185, b: 129, a: 255 }),
      specularColor: ssResolveCssColor(probe, el.getAttribute("specular-color") || "#ffffff", { r: 255, g: 255, b: 255, a: 255 }),
      ambientStrength: ssParseNumAttr(el, "ambient", 0.25),
      diffuseStrength: ssParseNumAttr(el, "diffuse", 0.78),
      specularStrength: ssParseNumAttr(el, "specular", 0.48),
      shininess: ssParseNumAttr(el, "shininess", 32),
      metallic: ssParseNumAttr(el, "metallic", 0),
      roughness: ssParseNumAttr(el, "roughness", 0),
      wireframe: el.getAttribute("wireframe") === "true"
    },
    castShadow: el.getAttribute("cast-shadow") === "true",
    receiveShadow: el.getAttribute("receive-shadow") === "true"
  };
  if (ch.length > 0) out.children = ch;
  return out;
}

function ssExtractScene3D(el, cs, probe) {
  const fromJson = ssResolveScenePayload(el.getAttribute("data-scene3d"));
  if (fromJson && typeof fromJson === "object") return fromJson;
  const meshEls = Array.from(el.children).filter(c => c.tagName && c.tagName.toLowerCase() === "ss-mesh");
  if (!el.hasAttribute("data-scene3d") && meshEls.length === 0) return null;
  const camEl = el.querySelector(":scope > ss-camera");
  const lightEl = el.querySelector(":scope > ss-light");
  const bg = ssParseRgba(cs.backgroundColor, { r: 8, g: 13, b: 24, a: 255 });
  return {
    clearColor: bg,
    camera: {
      px: camEl ? ssParseNumAttr(camEl, "px", 0) : 0,
      py: camEl ? ssParseNumAttr(camEl, "py", 1.8) : 1.8,
      pz: camEl ? ssParseNumAttr(camEl, "pz", 4.5) : 4.5,
      targetX: camEl ? ssParseNumAttr(camEl, "tx", 0) : 0,
      targetY: camEl ? ssParseNumAttr(camEl, "ty", 0) : 0,
      targetZ: camEl ? ssParseNumAttr(camEl, "tz", 0) : 0,
      upX: 0, upY: 1, upZ: 0,
      fovDeg: camEl ? ssParseNumAttr(camEl, "fov", 48) : 48,
      nearClip: 0.1, farClip: 100
    },
    dirLight: {
      dx: lightEl ? ssParseNumAttr(lightEl, "dx", -0.45) : -0.45,
      dy: lightEl ? ssParseNumAttr(lightEl, "dy", -0.82) : -0.82,
      dz: lightEl ? ssParseNumAttr(lightEl, "dz", -0.38) : -0.38,
      color: { r: 255, g: 255, b: 255, a: 255 },
      intensity: lightEl ? ssParseNumAttr(lightEl, "intensity", 1.0) : 1.0
    },
    ambientColor: { r: 24, g: 34, b: 56, a: 255 },
    meshes: meshEls.map(m => ssDomMeshNode(m, probe))
  };
}

function ssExtractLightThemeTokens(probe, baseTokens) {
  let hasLightRule = false;
  try {
    for (const ss of Array.from(document.styleSheets || [])) {
      let rules = null;
      try { rules = ss.cssRules; } catch (e) { rules = null; }
      if (!rules) continue;
      for (const r of Array.from(rules)) {
        const st = r.selectorText || "";
        if (st.includes("data-theme") && st.includes("light")) { hasLightRule = true; break; }
      }
      if (hasLightRule) break;
    }
  } catch (e) {}
  if (!hasLightRule) return null;
  const docEl = document.documentElement;
  const prevAttr = docEl.getAttribute("data-theme");
  docEl.setAttribute("data-theme", "light");
  const lightTok = ssExtractThemeTokens(probe);
  if (prevAttr === null) docEl.removeAttribute("data-theme");
  else docEl.setAttribute("data-theme", prevAttr);
  if (lightTok && baseTokens && JSON.stringify(lightTok) === JSON.stringify(baseTokens)) return null;
  return lightTok;
}
"""