# Troubleshooting

| Symptom | What to check |
| --- | --- |
| CLI or Zig not found | PATH, new terminal, executable name and permissions. |
| Runtime not found | Keep the matching runtime beside the CLI or on PATH. |
| Missing shared library | Extract the complete bundle; verify OS/architecture and host libraries. |
| Wrong Zig version | Compare `zig version` to the chosen SDK/release requirements. |
| Cannot read `game.toml` | Run from the project root. |
| Script import fails | Run through Zengy, not CPython; check supported APIs. |
| Physics does nothing | Confirm an active compatible solver; core without backend is not a simulation. |
| Native package build fails | Verify Git/curl/tar, Zig, source revision and SDK dependency; Rapier needs Rust. |
| ABI mismatch | Do not mix native packages from a different engine revision. |
| Desktop starter fails | Capture runtime logs; check driver/runtime and UI service initialization. |

First run `zengy doctor` and then `zengy run --headless --ticks 1` from a disposable project. A headless success does not prove GPU startup. Include OS, CPU/GPU, driver, exact engine and Zig versions, command and full error when filing an issue. Avoid deleting your project to repair the CLI.

## See also

- [Installation](installation.md)
- [Doctor](../cli/doctor.md)

## Source reference

- [tools/cli/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/main.zig)
- [tools/cli/project.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/project.zig)
- [apps/runtime/src/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/apps/runtime/src/main.zig)
