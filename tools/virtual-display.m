// Plugs in a virtual screen of 1600 x 1000 points at double density, makes it
// the main one, and keeps it until the program is stopped.
//
// Only for photographs on build machines. The app never uses this: the
// interface is not public.

#import <Cocoa/Cocoa.h>

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height refreshRate:(double)rate;
@end
@interface CGVirtualDisplaySettings : NSObject
@property(nonatomic) unsigned int hiDPI;
@property(retain, nonatomic) NSArray *modes;
@end
@interface CGVirtualDisplayDescriptor : NSObject
@property(retain, nonatomic) dispatch_queue_t queue;
@property(retain, nonatomic) NSString *name;
@property(nonatomic) unsigned int maxPixelsWide, maxPixelsHigh, productID, vendorID, serialNum;
@property(nonatomic) CGSize sizeInMillimeters;
@end
@interface CGVirtualDisplay : NSObject
@property(readonly, nonatomic) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

int main(void) {
    @autoreleasepool {
        CGVirtualDisplayDescriptor *descriptor = [CGVirtualDisplayDescriptor new];
        descriptor.queue = dispatch_get_main_queue();
        descriptor.name = @"Photo";
        descriptor.maxPixelsWide = 3200;
        descriptor.maxPixelsHigh = 2000;
        descriptor.sizeInMillimeters = CGSizeMake(344, 215);
        descriptor.productID = 0x1234;
        descriptor.vendorID = 0x3456;
        descriptor.serialNum = 1;
        CGVirtualDisplay *display = [[CGVirtualDisplay alloc] initWithDescriptor:descriptor];
        CGVirtualDisplaySettings *settings = [CGVirtualDisplaySettings new];
        settings.hiDPI = 1;
        settings.modes = @[ [[CGVirtualDisplayMode alloc] initWithWidth:1600 height:1000 refreshRate:60] ];
        BOOL works = [display applySettings:settings];

        CGDisplayConfigRef change;
        CGBeginDisplayConfiguration(&change);
        CGDirectDisplayID old = CGMainDisplayID();
        CGConfigureDisplayOrigin(change, display.displayID, 0, 0);
        if (old != display.displayID) CGConfigureDisplayOrigin(change, old, 1600, 0);
        CGError error = CGCompleteDisplayConfiguration(change, kCGConfigureForSession);
        NSLog(@"virtual display %u works=%d error=%d main=%u", display.displayID, works, error, CGMainDisplayID());
        for (NSScreen *screen in NSScreen.screens)
            NSLog(@"screen %@ scale %.0f", NSStringFromRect(screen.frame), screen.backingScaleFactor);
        dispatch_main();
    }
}
