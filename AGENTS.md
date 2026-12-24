# Moji Moji

- Keep shared modules in the root Swift package. App code and tests belong in `apps/MojiMoji`.
  Edit Tuist manifests and regenerate for dependency, target or buildable-folder changes.
- Use native SwiftUI controls and local `DesignSystem` tokens. App targets default to MainActor.
- Express behavior in code and focused tests. Keep app tests to logic, storage and transport.
  Check UI changes in the running app with an isolated profile and a disposable recipient.
- Update the [feature map](apps/MojiMoji/Documentation/FeatureMap.md) only when you add, remove
  or rename a feature or change how users reach it. Keep entries short.
- Run `scripts/check`. Use `scripts/check --full` for model changes and `scripts/check-emoji-data`
  for catalog generation changes. See the [README](README.md) for app schemes and isolation limits.
- Use fakes for cloud requests. Keep paid calls and changes to system settings explicit.
  Clean up your temporary files and processes. Report what you verified and any gaps.
