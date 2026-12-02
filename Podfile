# Google ML Kit digital ink (handwriting recognition, runs on the iPad).
platform :ios, '26.0'
project 'SuperiorNotes.xcodeproj'

target 'SuperiorNotes' do
  use_frameworks! :linkage => :static
  pod 'GoogleMLKit/DigitalInkRecognition'
  target 'SuperiorNotesLogicTests' do
    inherit! :search_paths
  end
end

target 'SuperiorNotesUITests' do
end

post_install do |pi|
  pi.pods_project.targets.each do |t|
    t.build_configurations.each do |c|
      c.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '16.0'
      c.build_settings['ENABLE_USER_SCRIPT_SANDBOXING'] = 'NO'
    end
  end
end
