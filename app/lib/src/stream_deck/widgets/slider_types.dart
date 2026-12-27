/// Dynamic button types that render an interactive slider rather than a tap button.
const Set<String> kSliderDynamicTypes = {
  'mixer_slider',
  'display_brightness_slider',
  'slider',
  'display_brightness',
};

/// Returns `true` when [dynamicType] represents any Stream Deck slider widget.
bool isSliderDynamicType(String? dynamicType) =>
    dynamicType != null && kSliderDynamicTypes.contains(dynamicType);
