## Pure JSON Parsers for Declarative Scene2D (PixiJS) and Scene3D (Three.js) IR specs.
## Layer 2 (core): imports contracts/*, ir_loader_v2, and std/json ONLY.

import std/json
import contracts/[geometry, scene_types]
import ./ir_loader_v2

func parseSpriteKind(s: string): Sprite2DKind =
  case s
  of "container": s2Container
  of "rect": s2Rect
  of "circle": s2Circle
  of "image": s2Image
  of "polygon": s2Polygon
  of "lineStrip", "linestrip": s2LineStrip
  else: s2Container

func parseBlend2D(s: string): Blend2DMode =
  case s
  of "additive": bmAdditive
  of "multiply": bmMultiply
  of "normal": bmNormal
  else: bmNormal

func parseGeom3D(s: string): Geometry3DKind =
  case s
  of "box": g3Box
  of "sphere": g3Sphere
  of "plane": g3Plane
  of "cylinder": g3Cylinder
  of "cone": g3Cone
  of "torus": g3Torus
  of "icosphere": g3Icosphere
  of "helix": g3Helix
  of "customMesh": g3CustomMesh
  else: g3Box

proc optF(n: JsonNode; k: string; def = 0.0'f32): float32 {.inline.} =
  if n != nil and n.hasKey(k) and n[k].kind in {JInt, JFloat}: numF32(n[k]) else: def

proc optC(n: JsonNode; k: string; def = Color()): Color {.inline.} =
  if n != nil and n.hasKey(k) and n[k].kind == JObject: parseColor(n[k]) else: def

proc parseSpriteNode(n: JsonNode): Sprite2DNode =
  if n == nil or n.kind != JObject:
    return Sprite2DNode(kind: s2Container, visible: true, scaleX: 1.0'f32, scaleY: 1.0'f32, alpha: 1.0'f32)
  var pts: seq[float32] = @[]
  if n.hasKey("points") and n["points"].kind == JArray:
    for p in n["points"]:
      if p.kind in {JInt, JFloat}: pts.add(numF32(p))
  var ch: seq[Sprite2DNode] = @[]
  if n.hasKey("children") and n["children"].kind == JArray:
    for ci in 0 ..< n["children"].len: ch.add(parseSpriteNode(n["children"][ci]))
  Sprite2DNode(
    id: (if n.hasKey("id"): n["id"].getStr() else: ""),
    kind: parseSpriteKind(if n.hasKey("kind"): n["kind"].getStr("container") else: "container"),
    visible: n.getOrDefault("visible").getBool(true),
    x: optF(n, "x"), y: optF(n, "y"),
    scaleX: optF(n, "scaleX", 1.0'f32), scaleY: optF(n, "scaleY", 1.0'f32),
    rotationRad: optF(n, "rotationRad"),
    anchorX: optF(n, "anchorX"), anchorY: optF(n, "anchorY"),
    width: optF(n, "width"), height: optF(n, "height"),
    alpha: optF(n, "alpha", 1.0'f32),
    color: optC(n, "color", Color(r: 255'u8, g: 255'u8, b: 255'u8, a: 255'u8)),
    strokeColor: optC(n, "strokeColor", Color(a: 0'u8)),
    strokeWidth: optF(n, "strokeWidth"),
    cornerRadius: optF(n, "cornerRadius"),
    imageId: (if n.hasKey("imageId"): n["imageId"].getStr() else: ""),
    points: pts,
    blend: parseBlend2D(if n.hasKey("blend"): n["blend"].getStr("normal") else: "normal"),
    zIndex: int32(n.getOrDefault("zIndex").getInt(0)),
    children: ch
  )

proc parseScene2DSpec*(n: JsonNode): Scene2D =
  if n == nil or n.kind != JObject: return Scene2D(cameraZoom: 1.0'f32)
  Scene2D(
    width: optF(n, "width", 400.0'f32),
    height: optF(n, "height", 300.0'f32),
    clearColor: optC(n, "clearColor", Color(r: 0'u8, g: 0'u8, b: 0'u8, a: 0'u8)),
    cameraX: optF(n, "cameraX"), cameraY: optF(n, "cameraY"),
    cameraZoom: optF(n, "cameraZoom", 1.0'f32),
    cameraRotRad: optF(n, "cameraRotRad"),
    root: parseSpriteNode(n.getOrDefault("root"))
  )

proc parseMeshNode(n: JsonNode): Mesh3DNode =
  if n == nil or n.kind != JObject: return Mesh3DNode()
  let matN = n.getOrDefault("material")
  let mat = Material3D(
    baseColor: optC(matN, "baseColor", Color(r: 16'u8, g: 185'u8, b: 129'u8, a: 255'u8)),
    specularColor: optC(matN, "specularColor", Color(r: 255'u8, g: 255'u8, b: 255'u8, a: 255'u8)),
    ambientStrength: optF(matN, "ambientStrength", 0.25'f32),
    diffuseStrength: optF(matN, "diffuseStrength", 0.78'f32),
    specularStrength: optF(matN, "specularStrength", 0.48'f32),
    shininess: optF(matN, "shininess", 32.0'f32),
    metallic: optF(matN, "metallic"),
    roughness: optF(matN, "roughness"),
    wireframe: matN != nil and matN.getOrDefault("wireframe").getBool(false)
  )
  var verts: seq[Vertex3D] = @[]
  if n.hasKey("customVerts") and n["customVerts"].kind == JArray:
    for v in n["customVerts"]:
      if v.kind == JObject:
        verts.add(Vertex3D(
          px: optF(v, "px"), py: optF(v, "py"), pz: optF(v, "pz"),
          nx: optF(v, "nx"), ny: optF(v, "ny", 1.0'f32), nz: optF(v, "nz"),
          u: optF(v, "u"), v: optF(v, "v")
        ))
  var indices: seq[uint32] = @[]
  if n.hasKey("customIndices") and n["customIndices"].kind == JArray:
    for iv in n["customIndices"]:
      if iv.kind == JInt:
        let idx = iv.getInt(-1)
        if idx >= 0 and idx < verts.len: indices.add(uint32(idx))
  var ch: seq[Mesh3DNode] = @[]
  if n.hasKey("children") and n["children"].kind == JArray:
    for ci in 0 ..< n["children"].len: ch.add(parseMeshNode(n["children"][ci]))
  Mesh3DNode(
    id: (if n.hasKey("id"): n["id"].getStr() else: ""),
    visible: n.getOrDefault("visible").getBool(true),
    geometry: parseGeom3D(if n.hasKey("geometry"): n["geometry"].getStr("box") else: "box"),
    px: optF(n, "px"), py: optF(n, "py"), pz: optF(n, "pz"),
    rx: optF(n, "rx"), ry: optF(n, "ry"), rz: optF(n, "rz"),
    sx: optF(n, "sx", 1.0'f32), sy: optF(n, "sy", 1.0'f32), sz: optF(n, "sz", 1.0'f32),
    material: mat,
    castShadow: n.getOrDefault("castShadow").getBool(false),
    receiveShadow: n.getOrDefault("receiveShadow").getBool(false),
    customVerts: verts,
    customIndices: indices,
    children: ch
  )

proc parseScene3DSpec*(n: JsonNode): Scene3D =
  if n == nil or n.kind != JObject: return Scene3D()
  let camN = n.getOrDefault("camera")
  let lightN = n.getOrDefault("dirLight")
  var meshes: seq[Mesh3DNode] = @[]
  if n.hasKey("meshes") and n["meshes"].kind == JArray:
    for mi in 0 ..< n["meshes"].len: meshes.add(parseMeshNode(n["meshes"][mi]))
  Scene3D(
    clearColor: optC(n, "clearColor", Color(r: 8'u8, g: 13'u8, b: 24'u8, a: 255'u8)),
    camera: Camera3D(
      px: optF(camN, "px", 0.0'f32), py: optF(camN, "py", 1.8'f32), pz: optF(camN, "pz", 4.5'f32),
      targetX: optF(camN, "targetX"), targetY: optF(camN, "targetY"), targetZ: optF(camN, "targetZ"),
      upX: optF(camN, "upX"), upY: optF(camN, "upY", 1.0'f32), upZ: optF(camN, "upZ"),
      fovDeg: optF(camN, "fovDeg", 48.0'f32),
      nearClip: optF(camN, "nearClip", 0.1'f32), farClip: optF(camN, "farClip", 100.0'f32)
    ),
    dirLight: Light3D(
      dx: optF(lightN, "dx", -0.45'f32), dy: optF(lightN, "dy", -0.82'f32), dz: optF(lightN, "dz", -0.38'f32),
      color: optC(lightN, "color", Color(r: 255'u8, g: 255'u8, b: 255'u8, a: 255'u8)),
      intensity: optF(lightN, "intensity", 1.0'f32)
    ),
    ambientColor: optC(n, "ambientColor", Color(r: 30'u8, g: 41'u8, b: 59'u8, a: 255'u8)),
    meshes: meshes
  )
