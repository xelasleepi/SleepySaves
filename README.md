# SSI: standalone saveinstance for Roblox

> **This project is AI-made.** [Claude](https://www.anthropic.com/claude), an AI model by Anthropic, wrote the code, the documentation and the benchmark, working in Claude Code. A person directed the work, chose what to build, and asked for proof instead of claims.
>
> It has been tested extensively in Roblox Studio with a simulated executor. **It has not yet been run on a live executor**, so read [Status](#status) before relying on it.

SSI saves the client's view of a Roblox game to a place file you can open in Studio. The goal is to save as much as a client can possibly see. It uses executor functions when they're available and falls back to engine tricks when they're not.

It replaces the discontinued `luau/UniversalSynSaveInstance` and its forks. Those depend on the deleted `luau/SomeHub` repo and no longer start.

## Why this one

Head-to-head against the community fork, on the same objects in the same Studio session ([full method and numbers](BENCHMARK.md)):

| | SSI | Fork |
|---|---|---|
| Property values identical after a save and reload (35,160 values, hidden ones included) | **99.98%** | 95.07% |
| Whole 66k-instance place, time | **10.6 s** | 48.2 s |
| Whole 66k-instance place, file size | **12.4 MB** (binary) | 85.8 MB (XML) |
| Starts as shipped | yes | no (a dependency it downloads is gone) |

The fork loses union geometry, CollectionService tags, weld offsets and MeshPart physics data. SSI's only misses were six values on one empty test MeshPart, which the engine recalculates on load anyway.

## Features

- **Binary `.rbxl` output** with LZ4 compression, about 9 times smaller than XML. The file is read back after writing, and SSI switches to XML automatically if the executor's `writefile` mangles binary data.
- **Streaming force-load.** SSI requests the map around a grid of points so a StreamingEnabled game loads fully. Parts that stream back out during the pass are still saved where they were.
- **Hidden properties from four sources:**
  - `getproperties` (bulk)
  - `gethiddenproperty`
  - the engine's own serializer (`SerializationService`) with a built-in binary reader, for unions, meshes, terrain, welds, SurfaceAppearances, curves and more
  - scriptable fallbacks
- **Scripts.**
  - Each decompile has a timeout, and scripts with the same bytecode are decompiled once.
  - The bytecode is kept as base64 when decompiling fails.
  - Results are cached on disk per game, so the next save of that game skips them.
  - An optional web fallback ([luacid.dev](https://luacid.dev/docs)) handles scripts your executor can't decompile.
- **Hidden scripts.** Modules and scripts that a game loads and then parents to nil or destroys, a common anti-saveinstance trick, are found through `getnilinstances`, `getinstances`, `getloadedmodules`, `getrunningscripts` and `getscripts`.
- **Extras** under `ServerStorage.SSI_Saved`: your PlayerGui, PlayerScripts and Backpack, nil-parented instances, recovered KeyframeSequences, and a terrain rebuild module when SmoothGrid can't be read.
- **One network dependency:** the Roblox API dump, which SSI caches. If it can't be downloaded, SSI falls back to ReflectionService.
- **Reports:** `report.json` (what was saved and which methods worked) and `assets.json` (every asset id, with use counts).

## Quick start

Paste into your executor:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/xelasleepi/SSI/main/ssi.luau"))()
```

With options:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/xelasleepi/SSI/main/ssi.luau"))({
	DecompileTimeout = 20,
	WebDecompile = true, -- send scripts your executor can't decompile to luacid.dev
})
```

Or put options in `getgenv().SSI_OPTIONS` before running it, or run a local copy with `loadstring(readfile("ssi.luau"))()`.

A small status label on screen shows progress. The console prints which executor functions were found and what each step managed.

### Common setups

```lua
-- Save one model instead of the whole game
loadstring(game:HttpGet(URL))({ Mode = "objects", Objects = { workspace.SomeModel } })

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

## Output

Everything goes to your executor's workspace folder, under `SSI/`:

| File | What it is |
|---|---|
| `<place> [<placeId>] <date>.rbxl` | the saved place (`.rbxm` in objects mode, `.rbxlx` / `.rbxmx` with `Format = "xml"`) |
| `... report.json` | counts per class, script stats, streaming summary, serializer stats, web-decompiler stats |
| `... assets.json` | every asset id found, with use counts and the properties it was used in |
| `... native.rbxl` | a second copy made by the executor's own `saveplace`, only on executors that have it (Volt) |
| `decompile-cache/<placeId>.json` | decompiled scripts, reused by the next save of the same game |
| `api-dump-<version>.json` | the cached API dump |

## Executor functions

SSI looks each function up under its common names and works with whatever is there. Only `writefile` is required.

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

## Status

**Checked in Roblox Studio with a simulated executor:**

- Engine round trips in both formats
- the whole-place save
- the LZ4 compressor
- the decompile cache, threads and the web decompiler (every error path, plus one real request to luacid.dev with a test script)
- hidden-script recovery
- the binary-to-XML fallback
- the terrain voxel fallback

**Not yet run on a live executor:**

- streaming
- real decompiling
- `gethiddenproperty` / `getproperties`
- the nil and hidden-script lists
- SafeMode
- the native copy
- whether SerializationService answers at your executor's identity

Every run prints which of these it found, and `report.json` records how each step went. Issues with those logs are welcome.

## Responsible use

Using an executor breaks Roblox's Terms of Use and can get your account banned. Saving a game doesn't give you any rights to it. Use SSI for your own games, for learning how things are built, or for archiving, and respect other creators' work.

## More documentation

- [docs/OPTIONS.md](docs/OPTIONS.md): every option
- [docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md): the save pipeline, how properties are read, the binary writer, streaming, the decompile pipeline
- [BENCHMARK.md](BENCHMARK.md): the comparison with the community fork, and how to reproduce it

## Credits

- Ideas and lessons from **UniversalSynSaveInstance** and its forks (nil-instance wrapping, attribute and tag encoding, which properties need fixes).
- The **Roblox API dump** comes from [MaximumADHD/Roblox-Client-Tracker](https://github.com/MaximumADHD/Roblox-Client-Tracker).
- File-format details come from the [rbx-dom](https://github.com/rojo-rbx/rbx-dom) docs and the [RobloxAPI spec](https://github.com/RobloxAPI/spec).
- The web decompiler is [luacid.dev](https://luacid.dev/docs). It isn't affiliated with this project.

## License

[MIT](LICENSE)
