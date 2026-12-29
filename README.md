# AOSStudio Build Tools

AOSStudio Build Tools compiles resources, converts bytecode, and aligns and signs APKs. The supported versions are 36.0.0 (the default), 36.1.0 and 37.0.0. Install each under `<sdk>/build-tools/<version>/` so projects can use different versions of the tools in the same SDK.

## Build targets

- `x86_64-linux-gnu` (glibc 2.38 or later)
- `x86_64-linux-musl`
- `aarch64-linux-gnu` (glibc 2.38 or later)
- `aarch64-linux-musl`
- `aarch64-macos`
- `x86_64-macos`
- `x86_64-windows`
- `aarch64-windows`

The macOS packages support macOS 12 or later. The Windows builds target Windows 10 or later. See the [build guide](docs/build.md) for prerequisites and commands.

## License

The terms in [LICENSE](LICENSE) cover the project build scripts, workflows, and documentation. Upstream tools and dependencies retain their respective licenses and notices.
