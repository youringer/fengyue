#import <UIKit/UIKit.h>
#import "SKAppDelegate.h"

int main(int argc, char *argv[])
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    int ret = UIApplicationMain(argc, argv, nil, NSStringFromClass([SKAppDelegate class]));
    [pool release];
    return ret;
}
