Pod::Spec.new do |s|
  s.name             = 'loop_flutter'
  s.version          = '0.1.0'
  s.summary          = 'Loop SDK for Flutter — push analytics, opt-out model, consent.'
  s.description      = <<-DESC
Loop SDK for Flutter provides push notification lifecycle analytics,
consent management (opt-out model), and device registration.
DESC
  s.homepage         = 'https://github.com/Big-Terence/loop'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Loop' => 'hello@loop.so' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.dependency 'Flutter'
  s.platform = :ios, '13.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'
end
