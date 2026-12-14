Pod::Spec.new do |s|
  s.name = 'FlutterLookin'
  s.version = '0.1.0'
  s.summary = 'FlutterLookin local inspector discovery.'
  s.description = s.summary
  s.homepage = 'https://github.com/zhangjie579/FlutterLookin'
  s.author = { 'FlutterLookin' => 'FlutterLookin' }
  s.source = { :git => 'https://github.com/zhangjie579/FlutterLookin.git' }
  s.source_files = 'ios/Classes/**/*.{h,m}'
  s.public_header_files = 'ios/Classes/FlutterLookinPlugin.h'
  s.dependency 'Flutter'
  s.platform = :ios, '13.0'
end
