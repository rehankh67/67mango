import UIKit

/// Extra drawing for snapped shapes (graph axes labels, polar grids). Filled in by the shapes engine.
enum ShapeDraw {
    static func underlay(_ s: Stroke, ctx: CGContext) {}
    static func overlay(_ s: Stroke, ctx: CGContext) {}
}
