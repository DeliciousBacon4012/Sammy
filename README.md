# Sammy

The Mac settings worth changing, in one list: the obvious ones most people change, the privacy and telemetry ones, and the hidden ones that otherwise need Terminal. Inspired by O&O ShutUp10. Native, with no third-party code, and everything stays on your Mac.

Sammy is early: the settings list is being built. See [docs/FEATURES.md](docs/FEATURES.md) for the plan and [docs/STATUS.md](docs/STATUS.md) for what works.

## Requirements

- macOS 26 Tahoe or later.
- Xcode 27 or later to build.

## Build from source

1. Clone the repository and open `Sammy.xcodeproj` in Xcode.
2. Select the **Sammy** scheme and **My Mac**, then press ⌘R.

To check a change the way every commit is checked:

```sh
scripts/check.sh
```

## License

MIT. See [LICENSE](LICENSE).
