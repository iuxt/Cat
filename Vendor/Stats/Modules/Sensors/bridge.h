//
//  bridge.h
//  Stats
//
//  Created by Serhiy Mytrovtsiy on 30/03/2021.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2021 Serhiy Mytrovtsiy. All rights reserved.
//
//  Based on https://github.com/yujitach/MenuMeters/blob/master/hardware_reader/applesilicon_hardware_reader.m
//

#ifndef CAT_SENSORS_BRIDGE_H
#define CAT_SENSORS_BRIDGE_H
#import <Foundation/Foundation.h>

typedef CFTypeRef IOReportSubscriptionRef;
#define kIOHIDEventTypeTemperature  15
#define kIOHIDEventTypePower        25
NSDictionary*AppleSiliconSensors(int page, int usage, int32_t type);
void AppleSiliconSensorsReset(void);
CFDictionaryRef IOReportCopyChannelsInGroup(CFStringRef a, CFStringRef b, uint64_t c, uint64_t d, uint64_t e);
IOReportSubscriptionRef IOReportCreateSubscription(void* a, CFMutableDictionaryRef b, CFMutableDictionaryRef* c, uint64_t d, CFTypeRef e);
CFDictionaryRef IOReportCreateSamples(IOReportSubscriptionRef a, CFMutableDictionaryRef b, CFTypeRef c);
CFStringRef IOReportChannelGetChannelName(CFDictionaryRef a);
CFStringRef IOReportChannelGetUnitLabel(CFDictionaryRef a);
int64_t IOReportSimpleGetIntegerValue(CFDictionaryRef a, int32_t b);

#endif
