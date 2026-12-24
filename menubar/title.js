// Draws the menu-bar title: <logo dir> then pairs of <logo name> <text>.
// Prints a base64 PNG, black on clear, which macOS tints like its own icons.
ObjC.import('AppKit');
function run(a) {
  var dir = a.shift(), H = 18, L = 15, x = 0, parts = [];
  var at = $({ NSFont: $.NSFont.menuBarFontOfSize(0) });
  for (var i = 0; i < a.length; i += 2) {
    if (i) x += 10;
    parts.push({ img: $.NSImage.alloc.initWithContentsOfFile(dir + '/' + a[i] + '.svg'), x: x });
    x += L + 4;
    var s = $(a[i + 1]);
    parts.push({ str: s, x: x });
    x += Math.ceil(s.sizeWithAttributes(at).width);
  }
  var h = $('0').sizeWithAttributes(at).height;
  var rep = $.NSBitmapImageRep.alloc.initWithBitmapDataPlanesPixelsWidePixelsHighBitsPerSampleSamplesPerPixelHasAlphaIsPlanarColorSpaceNameBytesPerRowBitsPerPixel(
    null, x * 2, H * 2, 8, 4, true, false, $.NSDeviceRGBColorSpace, 0, 0);
  rep.size = $.NSMakeSize(x, H);
  $.NSGraphicsContext.setCurrentContext($.NSGraphicsContext.graphicsContextWithBitmapImageRep(rep));
  parts.forEach(function (p) {
    if (p.img) p.img.drawInRect($.NSMakeRect(p.x, (H - L) / 2, L, L));
    else p.str.drawAtPointWithAttributes($.NSMakePoint(p.x, (H - h) / 2), at);
  });
  return ObjC.unwrap(rep.representationUsingTypeProperties($.NSBitmapImageFileTypePNG, $.NSDictionary.dictionary)
    .base64EncodedStringWithOptions(0));
}
