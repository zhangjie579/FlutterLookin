# Flutter podhelper installs from ios/, while direct Git pods use the repo root.
Pod::Specification.from_file(File.expand_path('../FlutterLookin.podspec', __dir__)).tap do |s|
  s.source_files = 'Classes/**/*.{h,m}'
  s.public_header_files = 'Classes/FlutterLookinPlugin.h'
end
