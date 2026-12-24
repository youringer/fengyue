#import <UIKit/UIKit.h>
#import "CBAppDelegate.h"

int main(int argc, char *argv[])
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    int ret = UIApplicationMain(argc, argv, nil, NSStringFromClass([CBAppDelegate class]));
    [pool release];
    return ret;
}
