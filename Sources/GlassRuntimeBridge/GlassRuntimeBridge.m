#import "GlassRuntimeBridge.h"

#import <CoreFoundation/CoreFoundation.h>
#import <math.h>

NS_ASSUME_NONNULL_BEGIN

static BOOL STIsBooleanNumber(id value) {
    if (![value isKindOfClass:[NSNumber class]]) {
        return NO;
    }
    return CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID();
}

NSArray<NSString *> * _Nullable STGlassFilterInputKeys(id filter) {
    if (filter == nil) {
        return nil;
    }
    @try {
        id value = [filter valueForKey:@"inputKeys"];
        if (![value isKindOfClass:[NSArray class]]) {
            return nil;
        }
        NSMutableArray<NSString *> *result = [NSMutableArray array];
        for (id item in (NSArray *)value) {
            if ([item isKindOfClass:[NSString class]]) {
                [result addObject:(NSString *)item];
            }
        }
        return [result copy];
    } @catch (NSException *exception) {
        (void)exception;
        return nil;
    }
}

NSString * _Nullable STGlassFilterName(id filter) {
    if (filter == nil) {
        return nil;
    }
    @try {
        id value = [filter valueForKey:@"name"];
        return [value isKindOfClass:[NSString class]] ? (NSString *)value : nil;
    } @catch (NSException *exception) {
        (void)exception;
        return nil;
    }
}

NSString * _Nullable STGlassFilterType(id filter) {
    if (filter == nil) {
        return nil;
    }
    @try {
        id value = [filter valueForKey:@"type"];
        return [value isKindOfClass:[NSString class]] ? (NSString *)value : nil;
    } @catch (NSException *exception) {
        (void)exception;
        return nil;
    }
}

BOOL STGlassFilterReadNumber(id filter, NSString *key, double *outValue) {
    if (filter == nil || key.length == 0 || outValue == NULL) {
        return NO;
    }
    @try {
        id value = [filter valueForKey:key];
        if (![value isKindOfClass:[NSNumber class]] || STIsBooleanNumber(value)) {
            return NO;
        }
        double number = [(NSNumber *)value doubleValue];
        if (!isfinite(number)) {
            return NO;
        }
        *outValue = number;
        return YES;
    } @catch (NSException *exception) {
        (void)exception;
        return NO;
    }
}

BOOL STGlassFilterWriteNumber(
    CALayer *layer,
    id filter,
    NSString * _Nullable filterName,
    NSString *key,
    double value
) {
    if (layer == nil || filter == nil || key.length == 0 || !isfinite(value)) {
        return NO;
    }
    NSNumber *boxed = @(value);
    BOOL succeeded = NO;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    @try {
        [filter setValue:boxed forKey:key];
        if (filterName.length > 0) {
            NSString *keyPath = [NSString stringWithFormat:@"filters.%@.%@", filterName, key];
            [layer setValue:boxed forKeyPath:keyPath];
        }
        succeeded = YES;
    } @catch (NSException *exception) {
        (void)exception;
        succeeded = NO;
    } @finally {
        [CATransaction commit];
    }
    return succeeded;
}

BOOL STGlassLayerCommitFilters(CALayer *layer, NSArray *filters) {
    if (layer == nil || filters == nil) {
        return NO;
    }
    BOOL succeeded = NO;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    @try {
        layer.filters = filters;
        succeeded = YES;
    } @catch (NSException *exception) {
        (void)exception;
        succeeded = NO;
    } @finally {
        [CATransaction commit];
    }
    return succeeded;
}

NS_ASSUME_NONNULL_END
