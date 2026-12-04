#ifndef GLASS_RUNTIME_BRIDGE_H
#define GLASS_RUNTIME_BRIDGE_H

#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN

/// Returns the filter's KVC `inputKeys` array if available, or nil on failure/exception.
NSArray<NSString *> * _Nullable STGlassFilterInputKeys(id filter);

/// Returns the filter's `name` property if available, or nil.
NSString * _Nullable STGlassFilterName(id filter);

/// Returns the filter's `type` property if available, or nil.
NSString * _Nullable STGlassFilterType(id filter);

/// Reads a finite numeric value (excluding booleans) for `key` from `filter`.
/// Returns YES and writes to `outValue` only when the value is a non-boolean NSNumber with a finite double value.
BOOL STGlassFilterReadNumber(id filter, NSString *key, double *outValue);

/// Writes a finite numeric value to `filter` (and `layer`'s filter keypath when `filterName` is non-empty)
/// with implicit Core Animation actions disabled.
BOOL STGlassFilterWriteNumber(
    CALayer *layer,
    id filter,
    NSString * _Nullable filterName,
    NSString *key,
    double value
);

/// Reassigns `layer.filters` inside a disabled-actions CATransaction so Core Animation observes mutated filters.
BOOL STGlassLayerCommitFilters(CALayer *layer, NSArray *filters);

NS_ASSUME_NONNULL_END

#endif
