//
// LegacyNetworkKit.h — the only public header an app needs.
//
// A small modern-HTTP client for iOS 5/6 (armv7). It ships its own OpenSSL
// 3.5.8 + libcurl 8.23 statically, so TLS 1.2/1.3 works on systems whose
// built-in stack is too old. Certificate verification is always on; there is
// no switch that turns it off.
//

#ifndef LEGACY_NETWORK_KIT_H
#define LEGACY_NETWORK_KIT_H

#import <Foundation/Foundation.h>

#import "LNKRequest.h"
#import "LNKResponse.h"
#import "LNKTask.h"
#import "LNKClient.h"

#endif
