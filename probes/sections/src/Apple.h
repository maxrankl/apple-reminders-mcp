// Minimal hand-written declarations of the public Apple APIs the probe uses, so that it can be
// built without Xcode. Nothing here comes from an Apple SDK header. Symbols are bound at launch.
#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
typedef long NSInteger;
typedef unsigned long NSUInteger;
typedef double NSTimeInterval;
typedef signed char SCHAR;
#if defined(__arm64__)
typedef bool BOOL;
#else
typedef signed char BOOL;
#endif
#define YES ((BOOL)1)
#define NO ((BOOL)0)
#define nil ((id)0)
#define NULLPTR ((void *)0)
typedef struct objc_class *Class;
typedef struct objc_object { Class isa; } *id;
typedef struct objc_selector *SEL;
typedef struct objc_method *Method;
typedef struct objc_property *objc_property_t;
typedef struct objc_ivar *Ivar;
typedef struct { double x, y, w, h; } NSRect;
typedef struct { unsigned long state; id __unsafe_unretained *itemsPtr; unsigned long *mutationsPtr; unsigned long extra[5]; } NSFastEnumerationState;

// libobjc
Class objc_getClass(const char *);
Class object_getClass(id);
Class class_getSuperclass(Class);
const char *class_getName(Class);
Method *class_copyMethodList(Class, unsigned *);
SEL method_getName(Method);
const char *method_getTypeEncoding(Method);
const char *sel_getName(SEL);
objc_property_t class_getProperty(Class, const char *);
const char *property_getAttributes(objc_property_t);
Ivar *class_copyIvarList(Class, unsigned *);
const char *ivar_getName(Ivar);
const char *ivar_getTypeEncoding(Ivar);

// libSystem
void free(void *);
void *dlopen(const char *, int);
char *dlerror(void);
int open(const char *, int, ...);
long write(int, const void *, size_t);
int close(int);
int fsync(int);
size_t strlen(const char *);
char *strstr(const char *, const char *);
int strcmp(const char *, const char *);
int getpid(void);
int getppid(void);
void exit(int) __attribute__((noreturn));
#define O_WRONLY 1
#define O_APPEND 8
#define O_CREAT 0x200
#define O_TRUNC 0x400

@class NSString, NSArray, NSDictionary, NSError, NSMethodSignature, NSDate;
@protocol NSObject
- (BOOL)respondsToSelector:(SEL)s;
- (BOOL)isKindOfClass:(Class)c;
- (id)retain;
- (oneway void)release;
- (id)autorelease;
- (NSString *)description;
- (Class)class;
- (BOOL)isEqual:(id)o;
@end
__attribute__((objc_root_class)) @interface NSObject <NSObject> { Class isa; }
+ (id)alloc;
+ (id)new;
- (id)init;
+ (Class)class;
- (NSMethodSignature *)methodSignatureForSelector:(SEL)s;
- (BOOL)respondsToSelector:(SEL)s;
- (BOOL)isKindOfClass:(Class)c;
- (id)retain;
- (oneway void)release;
- (id)autorelease;
- (NSString *)description;
- (Class)class;
- (BOOL)isEqual:(id)o;
@end
@interface NSString : NSObject
+ (id)stringWithFormat:(NSString *)f, ...;
+ (id)stringWithUTF8String:(const char *)s;
- (id)initWithFormat:(NSString *)f arguments:(__builtin_va_list)a;
- (const char *)UTF8String;
- (BOOL)isEqualToString:(NSString *)o;
- (BOOL)hasPrefix:(NSString *)o;
- (NSUInteger)length;
- (NSString *)uppercaseString;
- (NSString *)stringByAppendingPathComponent:(NSString *)c;
@end
@interface NSArray : NSObject
+ (id)arrayWithObjects:(const id *)o count:(NSUInteger)n;
- (NSUInteger)count;
- (id)objectAtIndex:(NSUInteger)i;
- (NSString *)componentsJoinedByString:(NSString *)s;
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s objects:(id *)b count:(NSUInteger)n;
- (BOOL)containsObject:(id)o;
@end
@interface NSMutableArray : NSArray
+ (id)array;
- (void)addObject:(id)o;
- (void)sortUsingSelector:(SEL)s;
@end
@interface NSSet : NSObject
+ (id)setWithArray:(NSArray *)a;
- (NSUInteger)count;
@end
@interface NSDictionary : NSObject
+ (id)dictionaryWithObjects:(const id *)o forKeys:(const id *)k count:(NSUInteger)n;
- (NSArray *)allKeys;
- (id)objectForKey:(id)k;
@end
@interface NSMutableDictionary : NSDictionary
+ (id)dictionary;
- (void)setObject:(id)o forKey:(id)k;
@end
@interface NSNumber : NSObject
+ (NSNumber *)numberWithBool:(BOOL)b;
+ (NSNumber *)numberWithLong:(long)b;
- (BOOL)boolValue;
- (long)longValue;
@end
@interface NSNull : NSObject
+ (id)null;
@end
@interface NSDate : NSObject
+ (id)date;
+ (id)dateWithTimeIntervalSinceNow:(NSTimeInterval)t;
- (NSTimeInterval)timeIntervalSince1970;
@end
@interface NSThread : NSObject
+ (void)sleepForTimeInterval:(NSTimeInterval)t;
@end
@interface NSUUID : NSObject
- (id)initWithUUIDString:(NSString *)s;
- (NSString *)UUIDString;
@end
@interface NSURL : NSObject
+ (id)URLWithString:(NSString *)s;
+ (id)fileURLWithPath:(NSString *)s;
- (NSString *)absoluteString;
@end
@interface NSError : NSObject
- (NSString *)domain;
- (NSInteger)code;
- (NSString *)localizedDescription;
@end
@interface NSException : NSObject
+ (void)raise:(NSString *)n format:(NSString *)f, ...;
- (NSString *)name;
- (NSString *)reason;
@end
@interface NSMethodSignature : NSObject
- (NSUInteger)numberOfArguments;
- (const char *)getArgumentTypeAtIndex:(NSUInteger)i;
- (const char *)methodReturnType;
@end
@interface NSInvocation : NSObject
+ (id)invocationWithMethodSignature:(NSMethodSignature *)s;
- (void)setTarget:(id)t;
- (void)setSelector:(SEL)s;
- (void)setArgument:(void *)p atIndex:(NSInteger)i;
- (void)getReturnValue:(void *)p;
- (void)invoke;
@end
@interface NSProcessInfo : NSObject
+ (NSProcessInfo *)processInfo;
- (NSString *)operatingSystemVersionString;
@end
@interface NSBundle : NSObject
+ (NSBundle *)mainBundle;
- (NSString *)bundlePath;
- (NSString *)bundleIdentifier;
@end
@interface NSDateComponents : NSObject
- (void)setYear:(NSInteger)v;
- (void)setMonth:(NSInteger)v;
- (void)setDay:(NSInteger)v;
- (void)setHour:(NSInteger)v;
- (void)setMinute:(NSInteger)v;
- (NSInteger)year;
- (NSInteger)month;
- (NSInteger)day;
- (NSInteger)hour;
- (NSInteger)minute;
@end
NSString *NSHomeDirectory(void);
NSString *NSStringFromClass(Class);
SEL NSSelectorFromString(NSString *);
