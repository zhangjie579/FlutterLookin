#import "FlutterLookinPlugin.h"

@interface FlutterLookinPlugin () <NSNetServiceDelegate>
@property(nonatomic, strong) NSNetService *service;
@end

@implementation FlutterLookinPlugin

+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar {
  FlutterLookinPlugin *plugin = [[FlutterLookinPlugin alloc] init];
  FlutterMethodChannel *channel =
      [FlutterMethodChannel methodChannelWithName:@"dev.flutterlookin/discovery"
                                 binaryMessenger:registrar.messenger];
  [registrar addMethodCallDelegate:plugin channel:channel];
}

- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
  if ([call.method isEqualToString:@"stop"]) {
    [self stopService];
    result(nil);
    return;
  }

  NSDictionary *arguments =
      [call.arguments isKindOfClass:[NSDictionary class]] ? call.arguments : nil;
  NSNumber *port = arguments[@"port"];
  NSString *path = arguments[@"path"];
  if (![call.method isEqualToString:@"publish"] ||
      ![port isKindOfClass:[NSNumber class]] || port.integerValue < 1 ||
      port.integerValue > 65535 ||
      ![path isKindOfClass:[NSString class]] ||
      [path rangeOfString:@"^/[a-zA-Z0-9_-]+/$"
                 options:NSRegularExpressionSearch].location == NSNotFound) {
    result(FlutterMethodNotImplemented);
    return;
  }

  NSBundle *bundle = [NSBundle mainBundle];
  id types = [bundle objectForInfoDictionaryKey:@"NSBonjourServices"];
  id description = [bundle objectForInfoDictionaryKey:@"NSLocalNetworkUsageDescription"];
  if (![types isKindOfClass:[NSArray class]] ||
      ![types containsObject:@"_flutterlookin._tcp"] ||
      ![description isKindOfClass:[NSString class]]) {
    result([FlutterError errorWithCode:@"configuration"
                              message:@"Add NSBonjourServices (_flutterlookin._tcp) and NSLocalNetworkUsageDescription to Info.plist"
                              details:nil]);
    return;
  }

  [self stopService];
  NSString *name = [bundle objectForInfoDictionaryKey:@"CFBundleDisplayName"];
  if (![name isKindOfClass:[NSString class]]) {
    name = bundle.bundleIdentifier ?: @"FlutterLookin";
  }
  NSString *instance = [NSString stringWithFormat:@"%@ · %d", name,
                            [NSProcessInfo processInfo].processIdentifier];
  NSNetService *publisher = [[NSNetService alloc] initWithDomain:@"local."
                                                         type:@"_flutterlookin._tcp."
                                                         name:instance
                                                         port:(int)port.integerValue];
  publisher.delegate = self;
  [publisher setTXTRecordData:[NSNetService dataFromTXTRecordDictionary:@{
    @"path" : [path dataUsingEncoding:NSUTF8StringEncoding]
  }]];
  self.service = publisher;
  [publisher publish];
  result(nil);
}

- (void)netService:(NSNetService *)sender didNotPublish:(NSDictionary<NSString *, NSNumber *> *)errorDict {
  NSLog(@"FlutterLookin Bonjour publish failed: %@", errorDict);
}

- (void)stopService {
  self.service.delegate = nil;
  [self.service stop];
  self.service = nil;
}

- (void)detachFromEngineForRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar {
  [self stopService];
}

- (void)dealloc {
  _service.delegate = nil;
  [_service stop];
}

@end
