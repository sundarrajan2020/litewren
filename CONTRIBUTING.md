# Contributing

Thanks for helping. Litewren aims to stay small, native and calm, so please open an issue before starting on a large feature.

1. Install the Xcode command line tools: `xcode-select --install`
2. Build: `./build.sh`, then `open build/Litewren.app`
3. Test: `./test.sh`. It uses pages served on your own Mac and needs a logged-in desktop session.

**Guidelines**
- No third-party dependencies.
- Add a test for behaviour you change, where possible.
- Respect Reduce Motion, Reduce Transparency and both light and dark mode.
- Keep page scripts in the isolated content world, so websites cannot see or call them.

`Sources/Browser.swift` holds the state, `Tab.swift` the web views, `Picker.swift` the script that hides items, and `Views.swift`, `Sidebar.swift` and `Overlays.swift` the interface.
