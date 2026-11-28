## Summary

- What changed and why?

## Verification

- [ ] `/usr/bin/python3 -B -m unittest discover -s Tests -v` passes (including `test_localization.py`)
- [ ] All Swift unit tests pass (`OrbPlacement`, `WindowResize`, `CompletionTracker`, `SessionPresentation`, `OrbMotion`, `TerminalTarget`)
- [ ] `./scripts/test-windows.sh` passes
- [ ] `./scripts/build.sh` builds Universal 2 (`arm64` + `x86_64`) targeting macOS 14.0+
- [ ] If UI strings or collector messages changed, both `zh-Hans.lproj` and `en.lproj` `Localizable.strings` are updated
- [ ] If panel/orb visuals changed, checked Light & Dark modes over pure white and pure black backgrounds and `FOCALWISP_DISABLE_LIQUID_GLASS=1` fallback
