# EVE preview tool benchmark

Measures how much CPU and memory an EVE Online preview tool uses, on your own PC, without EVE running. It opens 20 stand-in clients, writes chat and combat logs for them as EVE would, starts the tool, and measures it for a minute each while:

1. nothing happens (**idle**)
2. every client's logs are being written to (**log traffic**)
3. the logs are written to and a different client comes to the front every second (**switching**)

## Quick start

1. **Use a Windows account you don't play EVE on**, a spare PC or a virtual machine. It has to be 64-bit Windows 10 or 11.
2. Install Python 3.10 or later, and Zig 0.17.1, which builds the stand-in client. In a terminal:

   ```
   winget install --id Python.Python.3.13 --exact
   winget install --id zig.zig --exact --version 0.17.1
   ```

   Or download them from [python.org](https://www.python.org/downloads/) and [ziglang.org](https://ziglang.org/download/) and add both to your PATH. Open a new terminal afterwards; `python --version` and `zig version` should each print a version.
3. Download this repository (**Code > Download ZIP** on GitHub) and unpack it.
4. Download the preview tools you want to measure, and install whatever they need, such as a .NET Desktop Runtime.
5. Close EVE and any preview tool that's running.
6. Open a terminal in `tools\benchmark` and check that a tool works, which takes about two minutes:

   ```
   python bench.py C:\Downloads\Tool.exe --quick --rounds 1
   ```

7. Measure it properly, along with any others you want to compare, and leave the PC alone until it's done. Each tool takes about 6 minutes a round, with 3 rounds by default:

   ```
   python bench.py C:\Downloads\Tool.exe C:\Downloads\Other.zip
   ```

8. The results are printed at the end and saved in `results`.

Ctrl+C stops it at any point and cleans up.

## Why not on your own account

The tools read every log in `Documents\EVE\logs` and some keep settings outside their own folder, so your real ones would get in the way. The benchmark checks for both and won't start if it finds any. The settings check only covers the tools it knows, so be careful with any other.

## Options

Give it a tool's exe, its zip as downloaded, or its folder. An exe is copied on its own, so pass the zip or folder if the tool needs other files beside it. To call a tool something else in the results, write `"My name=C:\Downloads\Tool.exe"`.

| Option | What it does |
|---|---|
| `--setups default,logs-on,logs-off` | Which setups to measure. `default` is the tool as it comes; the others turn its log reading on or off |
| `--rounds 3` | How many times to measure each |
| `--pause` | Waits after each round's first launch so you can set the tool up by hand |
| `--quick` | A minute and a half a round, to check that a tool works. Its figures aren't reliable enough to compare |
| `--yes` | Starts without asking |

It knows how to turn log reading on and off in EVE-Maj Preview, EVE-O Preview by EveOPlus and by lemonpies, EVE-X-Preview by khivus, EVE MultiPreview, EVE-APM Preview and EVE-IW-Preview. EVE-O Preview by Phrynohyas and by Proopai, and Nicotine, read no logs. Any other tool runs on its defaults.

EVE-Maj Preview's published figures were measured with `--setups default,logs-on,logs-off`; its Performance table shows the runs with logs on.

## Reading the results

Each run gets a folder in `results`:

- `summary.md`: a table of the medians, with your PC's processor, Windows version and graphics
- `results.csv`: every round
- `details.json`: every round with notes on what was closed or minimised along the way
- Screenshots of what each tool was showing. **They show your whole desktop**, so look at them before you share them, and look at them anyway: a tool that isn't showing its previews isn't worth comparing

CPU is in milliseconds per second: 1000 is one processor core kept fully busy. The compositor is `dwm.exe`, the part of Windows that draws the previews on screen, and it covers everything on the desktop.

**Only compare figures from the same PC.** They change with the processor, the graphics card, the screen and the Windows version, so measure every tool you want to compare yourself, and don't set them against numbers published from another machine. Differences under about 10% are too small to mean anything.

A round is left out of the medians, with the reason in the summary, when the tool shows fewer windows than there are clients, exits early, or a client doesn't come to the front.

## How it measures

- Each tool runs from a temporary copy. Its first launch isn't measured: it saves its settings, any wizard or main window is minimised, and it's closed. Its second launch is given 90 seconds to settle, then measured
- CPU comes from the processor cycles Windows counts for the tool and every process it starts, not the coarser CPU time in Task Manager
- Update checks are turned off where the benchmark knows how
- The clients are plain windows with a character name, not a game, so nothing here shows how a tool affects EVE's frame rate

Afterwards it deletes the temporary copy, the logs it wrote, and the settings folders the tool made.

## Adding a tool

Add an entry to `TOOLS` in `tools.py` with the exe's name and every folder it saves settings in outside its own, which is what protects someone's real settings. To measure it with log reading on and off, give it a function that changes its settings file. If another tool's exe has the same name, give both the `versions` they cover.

`python -m unittest`, run in this folder, checks the parts that delete or refuse; it opens no windows.

## The stand-in client

`client.zig` is a small window titled like an EVE client. It's built as `exefile.exe` because that's how the tools recognise one.

`bench.py` builds it the first time it runs, and again whenever `client.zig` changes. To build it yourself, run this in this folder:

```
zig build-exe client.zig -target x86_64-windows -O ReleaseSmall -fstrip --subsystem windows -luser32 -lgdi32 --name exefile
```

To run the benchmark on a PC without Zig, build it on another one and copy this folder over with `exefile.exe` in it.
