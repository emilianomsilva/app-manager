## Pure 2D (PixiJS-style) & 3D (Three.js-style) Scene Graph & Math Contracts.
## Layer 1 (contracts): zero external/OS/C FFI imports; fixed-width primitives only.

import ./geometry

type
  Vec2* = object
    x*, y*: float32

  Vec3* = object
    x*, y*, z*: float32

  Vec4* = object
    x*, y*, z*, w*: float32

  Mat4* = object
    m*: array[16, float32] ## column-major 4x4 matrix

  Blend2DMode* = enum
    bmNormal
    bmAdditive
    bmMultiply

  Sprite2DKind* = enum
    s2Container
    s2Rect
    s2Circle
    s2Image
    s2Polygon
    s2LineStrip

  Sprite2DNode* = object
    id*: string
    kind*: Sprite2DKind
    visible*: bool
    x*, y*: float32
    scaleX*, scaleY*: float32
    rotationRad*: float32
    anchorX*, anchorY*: float32
    width*, height*: float32
    alpha*: float32
    vx*, vy*: float32
    life*: float32
    color*: Color
    strokeColor*: Color
    strokeWidth*: float32
    cornerRadius*: float32
    imageId*: string
    points*: seq[float32]
    blend*: Blend2DMode
    zIndex*: int32
    children*: seq[Sprite2DNode]

  Scene2D* = object
    width*, height*: float32
    clearColor*: Color
    cameraX*, cameraY*, cameraZoom*, cameraRotRad*: float32
    root*: Sprite2DNode

  Geometry3DKind* = enum
    g3Box
    g3Sphere
    g3Plane
    g3Cylinder
    g3Cone
    g3Torus
    g3Icosphere
    g3Helix
    g3CustomMesh

  Vertex3D* = object
    px*, py*, pz*: float32
    nx*, ny*, nz*: float32
    u*, v*: float32

  Material3D* = object
    baseColor*: Color
    specularColor*: Color
    ambientStrength*: float32
    diffuseStrength*: float32
    specularStrength*: float32
    shininess*: float32
    metallic*: float32   ## 0=dielectric, 1=metal (Phase 20.4 PBR terms); 0 preserves legacy look
    roughness*: float32  ## 0=smooth .. 1=rough (Phase 20.4); scales specular lobe
    wireframe*: bool

  Mesh3DNode* = object
    id*: string
    visible*: bool
    geometry*: Geometry3DKind
    customVerts*: seq[Vertex3D]
    customIndices*: seq[uint32]
    px*, py*, pz*: float32
    rx*, ry*, rz*: float32
    sx*, sy*, sz*: float32
    material*: Material3D
    castShadow*: bool    ## Phase 20.3: contributes to the shadow depth map
    receiveShadow*: bool ## Phase 20.3: fragments sample the shadow map
    children*: seq[Mesh3DNode]

  Camera3D* = object
    px*, py*, pz*: float32
    targetX*, targetY*, targetZ*: float32
    upX*, upY*, upZ*: float32
    fovDeg*, nearClip*, farClip*: float32

  Light3D* = object
    dx*, dy*, dz*: float32
    color*: Color
    intensity*: float32

  Scene3D* = object
    clearColor*: Color
    camera*: Camera3D
    dirLight*: Light3D
    ambientColor*: Color
    meshes*: seq[Mesh3DNode]

  MeshDrawCmd3D* = object
    model*: Mat4
    mvp*: Mat4
    verts*: seq[Vertex3D]
    indices*: seq[uint32]
    material*: Material3D
    castShadow*: bool
    receiveShadow*: bool

  Scene3DFrame* = object
    clearColor*: Color
    camPos*: Vec3
    light*: Light3D
    ambientColor*: Color
    lightVP*: Mat4       ## Phase 20.3 directional shadow camera (ortho * lookAt)
    hasShadow*: bool     ## any castShadow/receiveShadow mesh in the scene
    draws*: seq[MeshDrawCmd3D]
