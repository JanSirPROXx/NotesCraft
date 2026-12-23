#if os(iOS)
  import NoteCraftCore
  import UIKit

  // The static content of a page (paper or PDF, images, ink, text) drawn as tiles. A page seen at
  // 6x zoom is far more pixels than a layer can hold, but only the part on screen has to exist: the
  // page is cut into tiles at the density it is seen at, the tiles near the view are drawn, and a
  // tile that has not arrived shows what was there a moment ago.
  //
  // Committing a stroke or erasing draws straight into the tiles that it touches, so the page never
  // shows a gap between the live ink being replaced and the page having it. Every change of the
  // page is a new generation; a tile is up to date when it shows the current one.
  @MainActor final class PageTileView: UIView {
    struct Content {
      var page: Page
      var assets: [String: Data]
    }

    private final class Tile {
      let id: TileGrid.ID
      let layer = CALayer()
      var image: CGImage?
      // The generation of the page the image shows, and the newest one asked for.
      var version = -1
      var requested = -1
      var task: Task<Void, Never>?
      init(id: TileGrid.ID) { self.id = id }
    }

    // What to draw: the page as it is right now, which is not always the page in the notebook (the
    // objects being moved are not in it, nor the strokes the eraser has taken away).
    var content: () -> Content? = { nil }
    // A page that is cheap to draw has the tiles on screen drawn at once, so it never shows an
    // empty sheet; a heavy one is drawn in the background and the old tile stays until it is ready.
    var drawsOnScreenAtOnce: () -> Bool = { true }

    private var grid = TileGrid(pageSize: Point(0, 0), density: 1)
    private var wantedPageSize = CGSize.zero
    private var wantedDensity: CGFloat = 0
    private var pageSize = CGSize.zero
    private(set) var density: CGFloat = 0
    private var tiles: [TileGrid.ID: Tile] = [:]
    // The layers of the previous density, shown until the new one has drawn what is on screen.
    private var retired: [CALayer] = []
    private var generation = 0
    // The strokes written while tiles were still being drawn, and a picture of each of them that is
    // shown above the tiles until those have it.
    private var journal = InkJournal()
    private var fresh: [CALayer] = []
    // The part of the page in the scroll view and a margin around it, in view points.
    private var onScreen = CGRect.null
    private var near = CGRect.null
    private var redrawPending = false
    private var scrollObservation: NSKeyValueObservation?
    private weak var scroll: UIScrollView?

    override init(frame: CGRect) {
      super.init(frame: frame)
      isUserInteractionEnabled = false
      isOpaque = false
      backgroundColor = .clear
    }
    required init?(coder: NSCoder) { fatalError("not supported") }

    // MARK: geometry

    // Page units per view point, and device pixels per page unit.
    private var pageUnitsPerPoint: Double {
      bounds.width > 0 ? Double(pageSize.width) / Double(bounds.width) : 1
    }
    private var pixelsPerPageUnit: Double { Double(density) / max(0.0001, pageUnitsPerPoint) }

    // Tile size in pixels: big tiles when the whole page is small on screen, so a PDF page is not
    // parsed twenty times to be drawn once.
    private func tilePixels(for density: CGFloat) -> Int { density > 3 ? 512 : 1024 }

    // The size of the page in page units and the pixel density it is shown at.
    func configure(pageSize: CGSize, density: CGFloat) {
      wantedPageSize = pageSize
      wantedDensity = density
      applyConfiguration()
    }

    private func applyConfiguration() {
      guard bounds.width > 0, bounds.height > 0, wantedDensity > 0, wantedPageSize.width > 0
      else { return }
      let boundsSize = Point(Double(bounds.width), Double(bounds.height))
      let sameDensity = density > 0 && abs(wantedDensity - density) / density < 0.02
      guard wantedPageSize != pageSize || !sameDensity || grid.pageSize != boundsSize else {
        return
      }
      pageSize = wantedPageSize
      density = wantedDensity
      // Tiles of another density are no use for the new grid, but they are all there is on screen
      // until the new ones are drawn.
      for tile in tiles.values {
        tile.task?.cancel()
        tile.layer.zPosition = -1
        retired.append(tile.layer)
      }
      tiles.removeAll()
      grid = TileGrid(pageSize: boundsSize, density: Double(density), tilePixels: tilePixels(for: density))
      refreshVisible(budget: 3, force: true)
    }

    override func layoutSubviews() {
      super.layoutSubviews()
      applyConfiguration()
      let budget = redrawPending ? 9 : 3
      let force = redrawPending
      redrawPending = false
      refreshVisible(budget: budget, force: force)
    }

    // MARK: what is on screen

    override func didMoveToWindow() {
      super.didMoveToWindow()
      scrollObservation?.invalidate()
      scrollObservation = nil
      scroll = nil
      guard window != nil else {
        releaseTiles()
        return
      }
      var ancestor = superview
      while let view = ancestor {
        if let found = view as? UIScrollView {
          scroll = found
          break
        }
        ancestor = view.superview
      }
      scrollObservation = scroll?.observe(\.contentOffset, options: []) { [weak self] _, _ in
        MainActor.assumeIsolated { self?.refreshVisible(budget: 3, force: false) }
      }
      refreshVisible(budget: 3, force: true)
    }

    private func refreshVisible(budget: Int, force: Bool) {
      guard let scroll, window != nil, bounds.width > 0 else { return }
      let view = scroll.bounds
      let margin = view.insetBy(dx: -view.width * 0.25, dy: -view.height * 0.25)
      let visible = convert(view, from: scroll).intersection(bounds)
      let close = convert(margin, from: scroll).intersection(bounds)
      guard force || visible != onScreen || close != near else { return }
      onScreen = visible
      near = close
      // A pinch changes what is on screen at every frame, and the density the tiles are drawn at
      // is about to change with it: nothing is drawn until it has settled.
      if scroll.isZooming || scroll.isZoomBouncing {
        scheduleSettledRefresh()
        return
      }
      update(budget: budget)
    }

    private static let maxTiles = 120
    private var settleScheduled = false
    private func scheduleSettledRefresh() {
      guard !settleScheduled else { return }
      settleScheduled = true
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
        guard let self else { return }
        self.settleScheduled = false
        self.refreshVisible(budget: 3, force: true)
      }
    }

    private func gridRect(_ rect: CGRect) -> Rect {
      Rect(x: Double(rect.minX), y: Double(rect.minY), width: Double(rect.width), height: Double(rect.height))
    }

    // Draws what is missing near the view, the middle of the screen first, and lets go of what is
    // far away. `budget` tiles of a light page are drawn right here, the rest in the background.
    private func update(budget: Int) {
      guard grid.count > 0 else { return }
      guard !near.isNull, !near.isEmpty else {
        dropTiles { _ in true }
        dropRetired()
        return
      }
      let keep = near.insetBy(dx: -near.width * 0.25, dy: -near.height * 0.25)
      dropTiles { !$0.layer.frame.intersects(keep) }
      let atOnce = drawsOnScreenAtOnce()
      var missing: [TileGrid.ID] = []
      for id in grid.ids(intersecting: gridRect(near)) {
        if let tile = tiles[id] {
          if tile.version == generation || tile.requested == generation { continue }
          // On its way, and only strokes were added since: they are put on it when it arrives.
          // Asked for again after every stroke, a tile of a full page would never be ready while
          // somebody writes, and the writing would not be seen.
          if !atOnce, tile.requested > tile.version, journal.missing(since: tile.requested) != nil {
            continue
          }
        }
        missing.append(id)
      }
      if !missing.isEmpty {
        let around = onScreen.isNull ? near : onScreen
        var remaining = atOnce ? budget : 0
        // However far it is zoomed, a page never holds more tiles than this.
        let room = max(0, Self.maxTiles - tiles.count)
        for id in grid.ordered(missing, around: gridRect(around)).prefix(room) {
          let tile = tiles[id] ?? makeTile(id)
          if remaining > 0, tile.layer.frame.intersects(onScreen) {
            renderNow(tile)
            remaining -= 1
          } else {
            request(tile)
          }
        }
      }
      dropRetiredIfDrawn()
      dropFreshIfCurrent()
    }

    private func dropTiles(where remove: (Tile) -> Bool) {
      var gone: [TileGrid.ID] = []
      for (id, tile) in tiles where remove(tile) { gone.append(id) }
      guard !gone.isEmpty else { return }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      for id in gone {
        tiles[id]?.task?.cancel()
        tiles[id]?.layer.removeFromSuperlayer()
        tiles[id] = nil
      }
      CATransaction.commit()
    }

    private func makeTile(_ id: TileGrid.ID) -> Tile {
      let tile = Tile(id: id)
      let r = grid.rect(of: id)
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      tile.layer.frame = CGRect(x: r.x, y: r.y, width: r.width, height: r.height)
      tile.layer.isOpaque = true
      tile.layer.contentsGravity = .resize
      tile.layer.magnificationFilter = .linear
      tile.layer.minificationFilter = .trilinear
      tile.layer.zPosition = 0
      layer.addSublayer(tile.layer)
      CATransaction.commit()
      tiles[id] = tile
      return tile
    }

    // The old tiles go once everything that is on screen has been drawn at the new density.
    private func dropRetiredIfDrawn() {
      guard !retired.isEmpty, !onScreen.isNull else { return }
      let visible = grid.ids(intersecting: gridRect(onScreen))
      guard visible.allSatisfy({ tiles[$0]?.image != nil }) else { return }
      dropRetired()
    }

    private func dropRetired() {
      guard !retired.isEmpty else { return }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      for layer in retired { layer.removeFromSuperlayer() }
      CATransaction.commit()
      retired.removeAll()
    }

    // MARK: drawing tiles

    private func docRect(of id: TileGrid.ID) -> CGRect {
      let r = grid.rect(of: id)
      let k = pageUnitsPerPoint
      return CGRect(x: r.x * k, y: r.y * k, width: r.width * k, height: r.height * k)
    }

    private func context(for id: TileGrid.ID) -> CGContext? {
      let size = grid.pixelSize(of: id)
      return CGContext(
        data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
          | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    // The page's units, y down, with the top left of the tile at the top left of the bitmap.
    private func applyPageTransform(_ c: CGContext, _ id: TileGrid.ID) {
      let rect = docRect(of: id)
      let size = grid.pixelSize(of: id)
      c.translateBy(x: 0, y: Double(size.height))
      c.scaleBy(x: pixelsPerPageUnit, y: -pixelsPerPageUnit)
      c.translateBy(x: -rect.minX, y: -rect.minY)
    }

    private func request(_ tile: Tile) {
      guard let content = content() else { return }
      tile.requested = generation
      let asked = generation
      let id = tile.id
      let rect = docRect(of: id)
      let size = grid.pixelSize(of: id)
      let resolution = pixelsPerPageUnit
      let gridAtRequest = grid
      tile.task?.cancel()
      tile.task = Task { @MainActor [weak self] in
        let rendered = await PageCacheWorker.shared.renderTile(
          content.page, assets: content.assets, origin: rect.origin, resolution: resolution,
          pixelWidth: size.width, pixelHeight: size.height)
        // A task that was cancelled has been replaced by a newer one, or its tile is gone.
        guard !Task.isCancelled, let self, self.grid == gridAtRequest, let tile = self.tiles[id]
        else { return }
        guard let rendered else {
          // Nothing was drawn: not on its way any more, so the next pass asks again.
          tile.requested = -1
          return
        }
        // A drawing that arrives after a newer one of the same tile is out of date.
        if asked >= tile.version {
          self.store(rendered.image, in: tile)
          tile.version = asked
          if let missing = self.journal.missing(since: asked) {
            self.add(missing, to: tile)
            tile.version = self.generation
          }
        }
        // The page has changed since this was asked for.
        if tile.version != self.generation, tile.requested != self.generation {
          self.request(tile)
        }
        self.dropRetiredIfDrawn()
        self.dropFreshIfCurrent()
      }
    }

    private func renderNow(_ tile: Tile) {
      guard let content = content(), let c = context(for: tile.id) else { return }
      tile.task?.cancel()
      applyPageTransform(c, tile.id)
      PageRenderer.render(content.page, assets: content.assets, in: c, cull: docRect(of: tile.id))
      store(c.makeImage(), in: tile)
      tile.version = generation
      tile.requested = generation
    }

    private func store(_ image: CGImage?, in tile: Tile) {
      tile.image = image
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      tile.layer.contents = image
      CATransaction.commit()
    }

    // MARK: changes to the page

    // The page changed in a way that is not a plain addition of a stroke. Every tile that has an
    // image and touches `area` (page units; all of them without one) is out of date and is drawn
    // again before the next frame; the others still show the page.
    func invalidate(inPageRect area: CGRect? = nil) {
      let previous = generation
      generation += 1
      journal.rewrite(generation: generation)
      // What was just written may be what is being taken back.
      dropFresh()
      if let area {
        for tile in tiles.values where tile.version == previous {
          if !docRect(of: tile.id).intersects(area) { tile.version = generation }
        }
      }
      redrawPending = true
      setNeedsLayout()
    }

    // A stroke was committed: it goes into the tiles it touches, and nothing else changes.
    func append(_ stroke: Stroke) {
      let area = Self.area(of: stroke)
      // On a tile that is still being drawn the stroke would not be seen before the tile is, and the
      // live ink goes away a moment after the pen lifts.
      let late = grid.ids(intersecting: gridRect(onScreen.isNull ? .zero : onScreen)).filter {
        tiles[$0]?.version != generation && docRect(of: $0).intersects(area)
      }
      journal.add(stroke, generation: generation + 1)
      advance(touching: area) { PageRenderer.stroke(stroke, in: $0) }
      for id in late { showFresh(stroke, area: area, on: id) }
    }

    private static func area(of stroke: Stroke) -> CGRect {
      let box = stroke.bounds
      let pad = stroke.width * 2 + 2
      return CGRect(
        x: box.x - pad, y: box.y - pad, width: box.width + 2 * pad, height: box.height + 2 * pad)
    }

    // One sheet for each late tile, no larger than the tile: they arrive one by one, and over a tile
    // that has the stroke already it would be seen twice (a highlighter twice as dark).
    private func showFresh(_ stroke: Stroke, area: CGRect, on id: TileGrid.ID) {
      let k = pageUnitsPerPoint
      let r = grid.rect(of: id)
      let whole = CGRect(x: area.minX / k, y: area.minY / k, width: area.width / k, height: area.height / k)
        .intersection(onScreen)
      guard !whole.isNull else { return }
      // On whole pixels, like the tile under it.
      let rect = CGRect(
        x: (whole.minX * density).rounded(.down) / density,
        y: (whole.minY * density).rounded(.down) / density,
        width: (whole.width * density).rounded(.up) / density + 1 / density,
        height: (whole.height * density).rounded(.up) / density + 1 / density
      ).intersection(CGRect(x: r.x, y: r.y, width: r.width, height: r.height))
      guard !rect.isNull, rect.width > 0, rect.height > 0 else { return }
      let format = UIGraphicsImageRendererFormat()
      format.scale = density
      format.opaque = false
      let picture = UIGraphicsImageRenderer(size: rect.size, format: format).image { context in
        let c = context.cgContext
        c.translateBy(x: -rect.minX, y: -rect.minY)
        c.scaleBy(x: 1 / k, y: 1 / k)
        PageRenderer.stroke(stroke, in: c)
      }
      let sheet = CALayer()
      sheet.contents = picture.cgImage
      sheet.zPosition = 1
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      sheet.frame = rect
      layer.addSublayer(sheet)
      CATransaction.commit()
      fresh.append(sheet)
    }
    // A sheet goes once the tiles under it show its stroke, or when it has left the screen.
    private func dropFreshIfCurrent() {
      dropFresh { sheet in
        // Inset: a rectangle that ends where a tile ends does not reach the next one.
        let seen = sheet.frame.intersection(onScreen).insetBy(dx: 0.01, dy: 0.01)
        guard !seen.isNull, !seen.isEmpty else { return true }
        return grid.ids(intersecting: gridRect(seen)).allSatisfy { tiles[$0]?.version == generation }
      }
    }
    private func dropFresh(where done: (CALayer) -> Bool = { _ in true }) {
      guard !fresh.isEmpty else { return }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      fresh.removeAll {
        guard done($0) else { return false }
        $0.removeFromSuperlayer()
        return true
      }
      CATransaction.commit()
    }

    // The eraser took ink away from `area` (page units): that part of each tile is drawn again from
    // the strokes that reach it.
    func patch(inPageRect area: CGRect, strokes: [Stroke], page: Page, assets: [String: Data]) {
      var patchPage = page
      patchPage.strokes = strokes
      journal.rewrite(generation: generation + 1)
      dropFresh()
      advance(touching: area) { c in
        c.saveGState()
        c.clip(to: area)
        PageRenderer.render(patchPage, assets: assets, in: c, cull: area)
        c.restoreGState()
      }
    }

    // A new generation in which only `area` differs: the tiles that were up to date and reach it
    // are drawn into, the other up-to-date ones are still right, and whatever was behind stays
    // behind and is drawn from the new page when it is asked for.
    private func advance(touching area: CGRect, _ draw: (CGContext) -> Void) {
      let previous = generation
      generation += 1
      var behind = false
      for tile in tiles.values {
        guard tile.version == previous else {
          behind = true
          continue
        }
        if docRect(of: tile.id).intersects(area) { drawInto(tile, draw) }
        tile.version = generation
      }
      if behind {
        redrawPending = true
        setNeedsLayout()
      } else {
        journal.settle()
      }
    }

    private func add(_ strokes: [Stroke], to tile: Tile) {
      let rect = docRect(of: tile.id)
      let reaching = strokes.filter { Self.area(of: $0).intersects(rect) }
      guard !reaching.isEmpty else { return }
      drawInto(tile) { c in
        for stroke in reaching { PageRenderer.stroke(stroke, in: c) }
      }
    }

    // Draws on top of what a tile shows, in page units.
    private func drawInto(_ tile: Tile, _ draw: (CGContext) -> Void) {
      guard let image = tile.image, let c = context(for: tile.id) else { return }
      let size = grid.pixelSize(of: tile.id)
      // The bitmap is empty, so the old picture is copied, not blended: blending ran alpha
      // arithmetic over every pixel of the tile for each stroke, the largest single cost of
      // committing one.
      c.saveGState()
      c.setBlendMode(.copy)
      c.interpolationQuality = .none
      c.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
      c.restoreGState()
      applyPageTransform(c, tile.id)
      draw(c)
      store(c.makeImage(), in: tile)
    }

    // The part of the page that is on screen, in view points; null while it is not.
    var visibleRect: CGRect { onScreen }

    // True once every tile on screen shows the current page.
    var isCurrent: Bool {
      guard !onScreen.isNull, grid.count > 0 else { return false }
      return grid.ids(intersecting: gridRect(onScreen)).allSatisfy { tiles[$0]?.version == generation }
    }

    // Drops everything, e.g. when the view leaves the screen.
    func releaseTiles() {
      for tile in tiles.values {
        tile.task?.cancel()
        tile.layer.removeFromSuperlayer()
      }
      for layer in retired { layer.removeFromSuperlayer() }
      tiles.removeAll()
      retired.removeAll()
      dropFresh()
      journal.settle()
      onScreen = .null
      near = .null
    }
  }
#endif
