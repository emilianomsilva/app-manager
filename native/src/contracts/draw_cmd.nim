## Pure 2D drawing command contracts mirroring spec/draw_cmd_schema_v1.json & v2.0.0.
## Layer 1 (contracts): imports geometry and style only.

import ./geometry
import ./style

const
  DrawCmdSchemaVersion* = "1.0.0"   ## spec/draw_cmd_schema_v1.json
  DrawCmdSchemaVersionV2* = "2.0.0" ## spec/draw_cmd_schema_v2.json

type
  DrawCmdKind* = enum
    cmdRect
    cmdText
    cmdClipPush
    cmdClipPop
    cmdShadow
    cmdGradient
    cmdImage
    cmdPath

  DrawCmd* = object
    ## `blend`: 0=normal alpha-over SRC_ALPHA/ONE_MINUS_SRC_ALPHA,
    ## 1=additive SRC_ALPHA/ONE, 2=multiply DST_COLOR/ZERO. Meaningful for
    ## cmdRect/cmdImage/cmdPath; carried from Sprite2DNode.blend by the
    ## Scene2D compiler (Phase 18.1). Common field (variant branches cannot
    ## redeclare the same name in Nim).
    blend*: int32
    case kind*: DrawCmdKind
    of cmdRect:
      rect*: Rect
      fillColor*: Color
      borderColor*: Color
      borderWidth*: float32
      radius*: float32
      radii*: CornerRadii
      hasRadii*: bool
      edgeWidths*: EdgeInsets
      edgeColors*: EdgeColors
      hasEdgeBorders*: bool
    of cmdText:
      x*: float32          ## left edge of the line box, logical px
      y*: float32          ## top edge of the line box, logical px
      lineHeight*: float32 ## glyphs are vertically centered in the line box
      text*: string
      fontSize*: float32
      fontWeight*: int32
      color*: Color
      italic*: bool
      monospace*: bool
    of cmdClipPush:
      clipRect*: Rect
    of cmdClipPop:
      discard
    of cmdShadow:
      shadowRect*: Rect
      shadowRadii*: CornerRadii
      offsetX*: float32
      offsetY*: float32
      blurRadius*: float32
      spreadRadius*: float32
      shadowColor*: Color
      inset*: bool
    of cmdGradient:
      gradRect*: Rect
      gradRadii*: CornerRadii
      gradient*: GradientSpec
      gradEdgeWidths*: EdgeInsets
      gradEdgeColors*: EdgeColors
    of cmdImage:
      imageRect*: Rect
      imageRadii*: CornerRadii
      imageId*: string
      tint*: Color
    of cmdPath:
      points*: seq[float32] ## alternating x, y in logical px
      closed*: bool
      pathFillColor*: Color
      strokeColor*: Color
      strokeWidth*: float32
