//
//  bridge.h
//  GPU
//
//  Copyright © 2026 Serhiy Mytrovtsiy. All rights reserved.
//

#ifndef CAT_GPU_BRIDGE_H
#define CAT_GPU_BRIDGE_H
#include <CoreFoundation/CoreFoundation.h>

// IOReport subscriptions are CF objects with Create ownership.
typedef CFTypeRef IOReportSubscriptionRef;

CFDictionaryRef IOReportCopyChannelsInGroup(CFStringRef a, CFStringRef b, uint64_t c, uint64_t d, uint64_t e);
int64_t IOReportSimpleGetIntegerValue(CFDictionaryRef a, int32_t b);
void IOReportMergeChannels(CFDictionaryRef a, CFDictionaryRef b, CFTypeRef null);
IOReportSubscriptionRef IOReportCreateSubscription(void* a, CFMutableDictionaryRef b, CFMutableDictionaryRef* c, uint64_t d, CFTypeRef e);
CFDictionaryRef IOReportCreateSamples(IOReportSubscriptionRef a, CFMutableDictionaryRef b, CFTypeRef c);
CFStringRef IOReportChannelGetGroup(CFDictionaryRef a);
CFStringRef IOReportChannelGetSubGroup(CFDictionaryRef a);
CFStringRef IOReportChannelGetChannelName(CFDictionaryRef a);
CFStringRef IOReportChannelGetUnitLabel(CFDictionaryRef a);

#endif
