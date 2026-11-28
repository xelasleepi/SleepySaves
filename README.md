# Sleepy Saves: standalone saveinstance for Roblox

*Called SSI before 1.4.0, at `github.com/xelasleepi/SSI`. Old links, including `ssi.luau` ones, still work.*

[![test](https://github.com/xelasleepi/SleepySaves/actions/workflows/test.yml/badge.svg)](https://github.com/xelasleepi/SleepySaves/actions/workflows/test.yml)

> **This project is AI-made.** [Claude](https://www.anthropic.com/claude), an AI model by Anthropic, wrote the code, the documentation and the benchmark, working in Claude Code. A person directed the work, chose what to build, and asked for proof instead of claims.
>
> It has been tested extensively in Roblox Studio with a simulated executor. **It has not yet been run on a live executor**, so read [Status](#status) before relying on it.

Sleepy Saves saves the client's view of a Roblox game to a place file you can open in Studio. The goal is to save as much as a client can possibly see. It uses executor functions when they're available and falls back to engine tricks when they're not.

It began as a replacement for the UniversalSynSaveInstance (USSI) forks, which stopped starting when the `luau/SomeHub` repo they download from went away. USSI itself is maintained again, at [codeberg.org/phoriah/UniversalSynSaveInstance](https://codeberg.org/phoriah/UniversalSynSaveInstance). Sleepy Saves takes USSI's scripts and option names: see [Coming from USSI](#coming-from-universalsynsaveinstance).

[docs/FEEDBACK.md](docs/FEEDBACK.md) goes through the problems USSI users reported, and how Sleepy Saves handles each one.

## Why this one

Head-to-head against `verysigmapro/UniversalSynSaveInstance-With-Save-Terrain`, the fork older USSI configs load, on the same objects in the same Studio session ([full method and numbers](BENCHMARK.md)). The current USSI on Codeberg is newer than that fork: it writes zstd binary files too, and [BENCHMARK.md](BENCHMARK.md) says where it stands.

| | Sleepy Saves | Fork |
|---|---|---|
| Property values identical after a save and reload (35,160 values, hidden ones included) | **99.98%** | 95.07% |
| Whole 66k-instance place, time | **10.6 s** (3.3 s with zstd, since 1.3.0) | 48.2 s |
| Whole 66k-instance place, file size | **12.4 MB** (6.2 MB with zstd) | 85.8 MB (XML) |
| Starts as shipped | yes | no (a dependency it downloads is gone) |

The fork loses union geometry, CollectionService tags, weld offsets and MeshPart physics data. Sleepy Saves' only misses were six values on one empty test MeshPart, which the engine recalculates on load anyway.

## Features

- **Binary `.rbxl` output**, compressed with zstd through EncodingService. That's native on every client, so it's fast without any executor function. LZ4 is the fallback. On the test place the file is 19 times smaller than XML.
- **Checks the file on disk.** Every file is read back after writing, in both formats. When it's cut off, Sleepy Saves writes it again in smaller pieces, then as XML. It never reports "done" over a broken file, which was USSI's most reported bug.
- **Crash recovery.** A script that crashed the game while being decompiled is skipped on the next save, and the decompile cache is saved while decompiling. After a crash while reading properties, the next save leaves out the executor function most likely behind it.
- **Streaming force-load.** Sleepy Saves requests the map around a grid of points so a StreamingEnabled game loads fully. Parts that stream back out during the pass are still saved where they were.
- **Hidden properties from every source a client has:**
  - `getproperties` and `gethiddenproperties` (bulk), each checked on a test Part before it's trusted
  - `gethiddenproperty`
  - `UGCValidationService`, on executors without a working `gethiddenproperty`
  - the engine's own serializer (`SerializationService`) with a built-in binary reader, for unions, meshes, terrain, welds, SurfaceAppearances, curves and more
  - scriptable fallbacks
- **Scripts.**
  - Each decompile has a timeout, and scripts with the same bytecode are decompiled once.
  - The bytecode is kept as base64 when decompiling fails.
  - Results are cached on disk per game, so the next save of that game skips them.
  - An optional web fallback ([luacid.dev](https://luacid.dev/docs)) handles scripts your executor can't decompile, and scripts it decompiled with some functions stubbed out. The version with fewer stubs is kept. When failures come from an outdated decompiler ("Bytecode version unhandled"), Sleepy Saves says so.
  - Scripts from published assets (models from the Creator Store, packages) get their original source, with comments. That includes server Scripts, which can't be saved any other way.
- **Hidden scripts.** Modules and scripts that a game loads and then parents to nil or destroys, a common anti-saveinstance trick, are found through `getnilinstances`, `getinstances`, `getloadedmodules`, `getmodules`, `getrunningscripts` and `getscripts`.
- **Animations.** The KeyframeSequences of the animations the game loaded are recovered, so they play in Studio. On a real game that was 87 animations; USSI saves none.
- **The game's UI where Studio shows it.** UI and scripts the game hands out at runtime go into StarterGui and StarterPlayerScripts.
- **Other players' tools and `leaderstats`**, which are often the only copy of a game's weapons on the client.
- **Extras** under `ServerStorage.SleepySaves`: your PlayerGui, PlayerScripts and Backpack, nil-parented instances, recovered KeyframeSequences, and a terrain rebuild module when SmoothGrid can't be read.
- **Files Studio can open.** Trees deeper than `MaxDepth` (1,000) are moved up, not dropped; Studio can't open about 1,750 levels. Unions whose geometry couldn't be read are listed, and can be saved as Parts.
- **`KillAllScripts` and `BoostFPS`** (both on with `SafeMode`) stop the game's scripts and 3D rendering while saving. Threads of game scripts are closed too, when the executor can tell which script owns a thread. The file keeps each script's own `Disabled` value.
- **One network dependency:** the Roblox API dump, which Sleepy Saves caches. If it can't be downloaded, Sleepy Saves falls back to ReflectionService.
- **Scripts-only saves** (`ScriptsOnly = true` or `Mode = "scripts"`): only scripts and the instances on the way to them. In the test place that's 1,254 of 66,039 instances and 2 s instead of 5.
- **Drop-in for USSI.** USSI's snippet, call forms (`saveinstance(game, options)`, `saveinstance(workspace.Map, options)`) and option names (`noscripts`, `timeout`, `mode`, `FilePath`, ...) all work. Option names are case-insensitive, and unknown ones are reported instead of ignored.
- **Reports:** `report.json` (what was saved, which methods worked, the seconds spent in each phase, and every script and property that couldn't be saved, with the reason) and `assets.json` (every asset id, with use counts). The status line shows a percentage and the time left.
- **Tested on every push.** GitHub Actions runs Sleepy Saves in [Lune](https://github.com/lune-org/lune) and reads every file it writes back with rbx-dom, an independent implementation of Roblox's formats ([Tests](#tests)).

## Quick start

Paste into your executor:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/xelasleepi/SleepySaves/main/sleepysaves.luau"))()
```

With options:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/xelasleepi/SleepySaves/main/sleepysaves.luau"))({
	DecompileTimeout = 20,
	WebDecompile = true, -- send scripts your executor can't decompile to luacid.dev
})
```

USSI's usual snippet (`local synsaveinstance = ...`, then `synsaveinstance(options)`) works too, through `saveinstance.luau`: see [Coming from USSI](#coming-from-universalsynsaveinstance).

Or put options in `getgenv().SLEEPYSAVES_OPTIONS` before running it, or run a local copy with `loadstring(readfile("sleepysaves.luau"))()`. What to save can also go first: `loadstring(...)(workspace.Map, { ... })` saves one model.

A small status label on screen shows progress. The console prints which executor functions were found and what each step managed.

### Common setups

```lua
-- Save one model instead of the whole game
loadstring(game:HttpGet(URL))(workspace.SomeModel)

-- Only the scripts (and the instances on the way to them)
loadstring(game:HttpGet(URL))({ ScriptsOnly = true })

-- XML instead of binary (for tools that only read .rbxlx)
loadstring(game:HttpGet(URL))({ Format = "xml" })

-- Smaller file, no extras
loadstring(game:HttpGet(URL))({ IgnoreDefaultProperties = true, SaveLocalPlayer = false, NilInstances = false })

-- Freeze the world first: kick yourself after streaming so nothing changes during the save
loadstring(game:HttpGet(URL))({ SafeMode = true })

-- Get the result in code
loadstring(game:HttpGet(URL))({ Callback = function(result) print(result.path, result.instances) end })
```

Every option is listed in **[docs/OPTIONS.md](docs/OPTIONS.md)**.

### Coming from UniversalSynSaveInstance

Keep your snippet and change the repo URL. `saveinstance.luau` takes the same arguments and option names:

```lua
local Params = { RepoURL = "https://raw.githubusercontent.com/xelasleepi/SleepySaves/main/", SSI = "saveinstance" }
local synsaveinstance = loadstring(game:HttpGet(Params.RepoURL .. Params.SSI .. ".luau", true), Params.SSI)()
synsaveinstance({ timeout = 15, SaveBytecode = true })
```

[The option table](docs/OPTIONS.md#coming-from-universalsynsaveinstance) shows what each USSI option becomes. A few have no effect because Sleepy Saves handles those cases itself. One difference in defaults: Sleepy Saves saves nil instances and default property values unless told not to.

## Output

Everything goes to your executor's workspace folder, whichever executor that is, under `SleepySaves/`. If the executor can't make that folder or write into it, the files go straight into the workspace folder instead:

| File | What it is |
|---|---|
| `<place> [<placeId>] <date>.rbxl` | the saved place (`.rbxm` in objects mode, `.rbxlx` / `.rbxmx` with `Format = "xml"`) |
| `... report.json` | counts per class, script stats, streaming summary, serializer stats, web-decompiler stats |
| `... assets.json` | every asset id found, with use counts and the properties it was used in |
| `... native.rbxl` | a second copy made by the executor's own `saveplace`, only on executors that have it (Volt) |
| `decompile-cache/<placeId>.json` | decompiled scripts, reused by the next save of the same game |
| `api-dump-<version>.json` | the cached API dump |

## Executor functions

Sleepy Saves looks each function up under its common names and works with whatever is there. Only `writefile` is required.

| Function | Used for | Without it |
|---|---|---|
| `writefile` | writing the file | can't save |
| `appendfile` | writing large files in 4 MB pieces | the whole file is built in memory, then written once |
| `readfile`, `isfile` | caches, write verification | no caches, no verification |
| `decompile` | script source | the bytecode is kept as base64 (`SaveBytecode`), or the web fallback is used if enabled |
| `getscriptbytecode` | deduplication, the cache key, the web fallback | no dedup by bytecode, no web fallback |
| `getscripthash` | the cache key | md5 of the bytecode is used instead |
| `gethiddenproperty`, `getproperties` | hidden properties | the engine serializer and scriptable fallbacks |
| `getnilinstances`, `getinstances` | nil-parented instances | not saved |
| `getloadedmodules`, `getrunningscripts`, `getscripts` | scripts the game hid | only what `getnilinstances` finds |
| `request` | the web decompiler, API dump fallback | no web decompiler |
| `crypt.base64encode`, `crypt.hash`, `lz4compress` | speed | built-in Luau versions |
| `setthreadidentity` | retrying the engine serializer at a higher identity | the serializer runs at the current identity |
| `saveplace` + `SaveInstanceOptions` | the native second copy (Volt) | skipped |
| `gethui` | the status GUI, excluding the executor's own UI | CoreGui |

## Limits

No client-side tool can get around these:

- **Server-only content never reaches the client.** That covers ServerScriptService, ServerStorage and the source of server `Script`s.
- **Decompiled source is a reconstruction.** Local variable names and comments are gone.
- **Private assets** (meshes, images, sounds, animations) load only for accounts that can access them. The save keeps their ids.

## Tests

`lune run tests/run.lune.luau` runs Sleepy Saves outside Roblox. It loads `sleepysaves.luau` in [Lune](https://github.com/lune-org/lune) against rbx-dom instances, saves a set of 44 instances that covers every common value type, and reads each file back with rbx-dom.

**What the 39 tests cover:**

- **Round trips:** model and place, as binary with zstd, binary with LZ4, and XML. Every property is compared: 1,630 values in the model, 1,674 in the place.
- **Codecs:** md5, base64 and LZ4.
- **Options:** the call forms, USSI option names and aliases, and unknown-option warnings.
- **`saveinstance.luau`:** the USSI snippet, run as written.
- **Bad executors:** a `writefile` that cuts files off, one that stops at NUL bytes, one that can't be worked around, and one that can't write into folders. `getproperties` and `gethiddenproperties` that return another shape.
- **Crash recovery:** the next save after a decompiler crash and after a property-read crash, each started from the "disk" as it was at the crash.
- **Features:**
  - published-asset sources, server Scripts included
  - `MaxDepth`, and a 6,000-deep XML tree
  - unreadable unions
  - `KillAllScripts` (scripts and their threads), and `SafeMode` on a client where rendering can't be turned off
  - runtime UI into StarterGui, other players' tools, `getmodules`, the UGCValidationService fallback
  - the web decompiler finishing stubbed-out scripts
  - the old `ssi.luau` link
  - `ScriptsOnly`, the ignore lists, `DataCallback`, `SourceCache`, `CopyToClipboard`
  - `report.json`'s problem list

They run on every push in GitHub Actions, after selene lints the code. `tests/options.studio.luau` runs the same option checks inside Studio.

## Status

**Checked in Roblox Studio with a simulated executor:**

- Engine round trips in both formats
- the whole-place save
- the LZ4 compressor
- the decompile cache, threads and the web decompiler (every error path, plus one real request to luacid.dev with a test script)
- hidden-script recovery
- the binary-to-XML fallback
- the terrain voxel fallback

**Run on a live executor:** 1.3.0 saved a real game on Wave 1.6.3, next to the current USSI on the same game ([BENCHMARK.md](BENCHMARK.md#a-real-game-on-wave-against-the-current-ussi)). Streaming, decompiling, `gethiddenproperty`, the nil and hidden-script lists and animation recovery all ran. On Wave, SerializationService didn't answer, so unions whose shape Wave's `gethiddenproperty` can't read were lost; USSI lost the same ones.

**Not yet run on a live executor:**

- SafeMode's kick and `KillAllScripts` thread closing
- the native copy (Volt only)
- `gethiddenproperties`, `getmodules` and the UGCValidationService fallback

Every run prints which of these it found, and `report.json` records how each step went. Issues with those logs are welcome.

## Responsible use

Using an executor breaks Roblox's Terms of Use and can get your account banned. Saving a game doesn't give you any rights to it. Use Sleepy Saves for your own games, for learning how things are built, or for archiving, and respect other creators' work.

## More documentation

- [docs/OPTIONS.md](docs/OPTIONS.md): every option
- [docs/FEEDBACK.md](docs/FEEDBACK.md): the problems USSI users reported, and what Sleepy Saves does about each
- [docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md): the save pipeline, how properties are read, the binary writer, streaming, the decompile pipeline
- [BENCHMARK.md](BENCHMARK.md): the comparison with the community fork, and how to reproduce it

## Credits

- Ideas and lessons from **UniversalSynSaveInstance** and its forks (nil-instance wrapping, attribute and tag encoding, which properties need fixes).
- The **Roblox API dump** comes from [MaximumADHD/Roblox-Client-Tracker](https://github.com/MaximumADHD/Roblox-Client-Tracker).
- File-format details come from the [rbx-dom](https://github.com/rojo-rbx/rbx-dom) docs and the [RobloxAPI spec](https://github.com/RobloxAPI/spec).
- The web decompiler is [luacid.dev](https://luacid.dev/docs). It isn't affiliated with this project.

## License

[MIT](LICENSE)
