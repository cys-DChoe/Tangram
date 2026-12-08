// dmg 창 배경 만들기 (640x360, 레티나용 2배 포함) — 왼쪽 앱 → 오른쪽 Applications 화살표 + 안내 문구
// 사용: tools/make_dmg_bg.sh
#import <Cocoa/Cocoa.h>
static void draw(CGFloat k) {   // k = 배율 (1 또는 2), 좌표는 위에서부터
    CGFloat W = 640*k, H = 360*k;
    NSGradient *g = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithSRGBRed:0.97 green:0.97 blue:1.0 alpha:1]
                                                  endingColor:[NSColor colorWithSRGBRed:0.90 green:0.92 blue:0.99 alpha:1]];
    [g drawInRect:NSMakeRect(0, 0, W, H) angle:-90];
    CGFloat y = H - 170*k;                                    // 아이콘 줄 높이 (flipped 아님 → 아래에서 위로)
    NSBezierPath *a = [NSBezierPath bezierPath];
    CGFloat x0 = 255*k, x1 = 385*k, t = 7*k, hw = 20*k, hl = 26*k;
    [a moveToPoint:NSMakePoint(x0, y + t)]; [a lineToPoint:NSMakePoint(x1 - hl, y + t)];
    [a lineToPoint:NSMakePoint(x1 - hl, y + hw)]; [a lineToPoint:NSMakePoint(x1, y)];
    [a lineToPoint:NSMakePoint(x1 - hl, y - hw)]; [a lineToPoint:NSMakePoint(x1 - hl, y - t)];
    [a lineToPoint:NSMakePoint(x0, y - t)]; [a closePath];
    [[NSColor colorWithSRGBRed:0.20 green:0.42 blue:0.98 alpha:0.85] setFill]; [a fill];
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new]; ps.alignment = NSTextAlignmentCenter;
    NSDictionary *at = @{ NSFontAttributeName: [NSFont systemFontOfSize:15*k weight:NSFontWeightMedium],
                          NSForegroundColorAttributeName: [NSColor colorWithWhite:0.25 alpha:1], NSParagraphStyleAttributeName: ps };
    [@"Tangram 을 Applications 폴더로 끌어다 놓으세요" drawInRect:NSMakeRect(0, 52*k, W, 24*k) withAttributes:at];
}
int main(int argc, char **argv) { @autoreleasepool {
    for (int k = 1; k <= 2; k++) {
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:640*k pixelsHigh:360*k bitsPerSample:8
            samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        rep.size = NSMakeSize(640, 360);                      // 2배 이미지도 화면 크기는 640x360 (dpi 144)
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        NSAffineTransform *tr = [NSAffineTransform transform]; [tr scaleBy:1.0/k]; [tr concat];   // rep.size 기준 좌표를 픽셀로
        draw(k);
        [NSGraphicsContext restoreGraphicsState];
        NSString *out = [NSString stringWithFormat:@"%s/bg%@.png", argv[1], k == 2 ? @"@2x" : @""];
        [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:out atomically:YES];
    }
}}
