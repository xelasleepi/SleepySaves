# How Sleepy Saves works

All of Sleepy Saves is one file, `sleepysaves.luau` (about 6,000 lines, no runtime dependencies besides the API dump). `saveinstance.luau` is a small USSI-compatible entry point that downloads and runs it. This page follows a save from start to finish.

## 1. Start-up

1. **Read the options.**
   - Names are matched case-insensitively against `DEFAULTS`.
   - USSI's names are translated (`noscripts`, `timeout`, `mode`, `FilePath`, ...), and names Sleepy Saves doesn't know are listed in a warning.
   - An instance or a list of instances passed before the options becomes what to save.
   - `IgnoreNotArchivable` and `Callback` mean different things in USSI and Sleepy Saves. They follow USSI's meaning when the options look like USSI's, which means any USSI-only name (a `mode` value Sleepy Saves doesn't have, such as `"full"`, counts; `"place"`, `"objects"` and `"scripts"` don't), or the `__USSI` flag that `saveinstance.luau` sets.
2. **Read what the last save of this place left behind** (`SleepySaves/last-run.json`). A save that never finished probably crashed the game. Sleepy Saves says in which phase, and turns off the executor function most likely behind it, unless you set that option yourself:
   - a crash while reading properties turns off `gethiddenproperty` (and `getproperties` after a second one)
   - a crash in the engine serializer turns off `UseSerializationService`
   - a crash in the streaming pass turns off `ForceStreaming`

   The record is updated as each phase starts.
3. **Wait for the game.** Sleepy Saves waits up to 30 s for `game:IsLoaded()`, then shows the status label and logs which executor functions it found.
4. **Find executor functions.** Each function is looked up under its common names (`getgenv()` first, then the global environment), so the same file runs on different executors.
5. **Test `gethiddenproperty` and `getproperties`.** `gethiddenproperty` has to return a boolean for `workspace.StreamingEnabled`. Some executors crash or return junk; on those it isn't used. `getproperties` has to return a name-to-value table with the right values for a test Part. Other executors have a function with that name that returns a list of names, or every value as a string; on those it isn't used either. `gethiddenproperties` gets the same check, and each value it gives must have the type `gethiddenproperty` gives. Without a working `gethiddenproperty`, `UGCValidationService:GetPropertyValue` becomes a source of hidden properties (`UseUGCValidation`).
   The output folder is checked the first time a file is written. Sleepy Saves makes `SleepySaves/` (each level of a nested `Folder`) and writes a small test file into it. When that fails, every file goes straight into the executor's workspace folder, so an executor without `makefolder` still gets the save.
6. **Pick fast versions where possible.** Each fast version is used only after it passes a known-answer test.
   - **EncodingService** is part of the engine, so every client has it. It gives Sleepy Saves native zstd (`CompressBuffer`), base64 and md5 (`ComputeBufferHash`). The zstd check compresses a probe and requires it to decompress back to the same bytes.
   - **The executor's own functions** still come first where they exist: `base64encode`, `crypt.hash` (md5) and `lz4compress`.
   - **Otherwise**, Sleepy Saves uses its built-in Luau versions.
7. **Load the API dump.** Sleepy Saves reads the cached `SleepySaves/api-dump-<version>.json`, else downloads it from `ApiDumpURLs`. If both fail, it uses `ReflectionService:GetPropertiesOfClass`. The dump decides which properties of each class are saved: those whose serialization is both `CanSave` and `CanLoad`. A short list of hidden properties that matter is added on top, because the dump hides them (`AttributesSerialize`, `Tags`, `WorldPivotData`, `Part0Internal`, MeshPart physics data, ...).
8. **Probe the engine serializer.** Sleepy Saves serializes a test Part with `SerializationService:SerializeInstancesAsync` and parses the result. If that works, the serializer becomes a source of hidden properties (section 4).

## 2. Streaming pass

This runs only when `Workspace.StreamingEnabled` is on and `ForceStreaming` is set.

1. **Raise the stream radius.** Sleepy Saves tries to raise `StreamingTargetRadius` and `StreamingMinRadius` on the client. The server still decides what it actually sends.
2. **Start catching streamed-out parts.** A `DescendantRemoving` listener records the parent of everything that leaves Workspace.
3. **Request points.** Each pass takes the bounds of every loaded part, lays a grid over them (`StreamStep`, 1 to 4 height layers), and calls `RequestStreamAroundAsync` at each new point, nearest first.
   - The bounds are measured again every pass, so the covered area grows as more of the map loads.
   - The passes stop when a pass adds no parts, or when `MaxStreamRequests`, `StreamBudgetSeconds` or `MaxStreamPasses` is reached.
4. **Keep what left.** Parts that streamed back out during the pass go back under their old parent in the saved tree. Parts whose parent is gone too go to `SleepySaves/StreamedOut`.

With `SafeMode`, Sleepy Saves kicks the local player at this point. The client keeps everything it has in memory, nothing streams out any more, and server-side checks can't react to the rest of the save. SafeMode also turns on the next two, unless you set them:

- **`KillAllScripts`** disables every running LocalScript and client Script (from `getrunningscripts`, and from a search of the game's services). Disabling a script stops its threads and connections, including code in modules it required. Each script's own `Disabled` value is remembered and written to the file.
  - A thread can outlive that: a module's loop, or a thread whose script the game destroyed. With `getallthreads` and `getscriptfromthread`, every suspended thread that belongs to a game script is closed too. Executor threads (`isexecutorthread`, or no script) and threads of CoreGui and CorePackages scripts are left alone.
- **`BoostFPS`** turns 3D rendering off until the save ends.

## 3. Building the tree

In place mode the roots are the normal place services: Workspace, Lighting, ReplicatedStorage, StarterGui, StarterPlayer, SoundService, Teams, MaterialService and so on.

- **Services in `IgnoreList`** are left out.
- **Unknown services** go into `SleepySaves/Service_<name>`.
- **Players.** `Player` objects aren't saved, and neither are other players' characters unless `SavePlayerCharacters` is on.
  - **Your PlayerGui and PlayerScripts.** Whatever StarterGui and StarterPlayerScripts don't already have (matched by class and name) was handed out at runtime, so it goes into those in the file, where Studio shows it (`LocalPlayerToStarter`). The live copies of what they do have go to `SleepySaves`.
  - **Other players** (`SaveOtherPlayers`): what reaches your client of theirs (Backpack tools, `leaderstats`, ...) goes to `SleepySaves/OtherPlayers/<name>`.
- **Roblox's runtime services** (`Stats`, `ScriptContext`, `NetworkClient`, `MemStorageService`, ...) are left out. They only hold counters and connections.
- **Classes Studio can't create** (Player, PlayerGui, PlayerScripts, PlayerMouse, AnimationTrack, ...) are written as Folders wherever they turn up, with their children intact.
- **`SleepySaves`** collects the extras:

| Folder | Contents |
|---|---|
| `PlayerGui`, `PlayerScripts`, `Backpack`, `StarterGear` | your client's live copies (what wasn't moved into StarterGui / StarterPlayerScripts). Roblox's own defaults (PlayerModule, chat, Freecam, ...) are skipped unless the game ships its own. |
| `OtherPlayers` | other players' Backpack tools, `leaderstats` and the rest |
| `NilInstances` | everything parented to nil (next section) |
| `StreamedOut` | parts that streamed out and had no saved parent |
| `Animations` | recovered KeyframeSequences (section 7) |
| `TerrainVoxels` | the voxel dump, only when SmoothGrid couldn't be read (section 8) |
| `Extra` | `ExtraInstances` |
| `README` | a ModuleScript with notes and the run info |

If ServerStorage isn't saved, `SleepySaves` gets a ServerStorage of its own.

### Too deep, and unions

- **`MaxDepth`** (1,000). Some games nest instances thousands deep, and Studio can't open a file nested about 1,750 levels deep. Below `MaxDepth`, the walk adds children to the ancestor at that depth instead, in order. Nothing is dropped.
- **Unions.** After the hidden properties are read, each union is checked for readable geometry: `AssetId`, `ChildData`, `ChildData2`, `MeshData`, `MeshData2` or `SolidMeshHolder`, from the serializer, `gethiddenproperty`, or a normal read. Unions with none are listed, because they'll be invisible in Studio. With `UnreadableUnions = "part"`, both writers save those as Parts. With `TreatUnionsAsParts`, they save every union that way.

### Scripts only

With `ScriptsOnly`, the walked tree is pruned before anything is read.

1. The tree is walked children first.
2. A node is kept if it's a script or has a kept child. The roots and `SleepySaves` always stay.
3. Everything else leaves the tree before properties are read, so the engine serializer, terrain and animations never see it.

What's left are the scripts with the instances on the way to them, each with all its properties. USSI's `"scripts"` mode saved the whole top-level tree around each script; its source carries a TODO to do this instead.

### Nil instances and hidden scripts

A common anti-saveinstance trick is to `require` a module, or start a script, and then parent it to nil or destroy it. The code keeps running, but it's no longer in the tree. Sleepy Saves collects nil roots from several places:

1. `getnilinstances()`, or `getinstances()` filtered to nil parents.
2. `getloadedmodules()`, `getrunningscripts()` and `getscripts()`. For each script, Sleepy Saves walks up to its top ancestor. If that isn't `game`, the whole detached tree is saved.

Some cases are handled specially:

- **Classes that must have a certain parent** to load get a wrapper, so they still load in Studio: an Attachment or Bone gets a Part, an Animator gets an AnimationController, a BaseWrap gets a MeshPart, and an AdPortal gets a Part.
- **The executor's own `gethui()` container** is often nil-parented too, and it's never saved.
- **Sleepy Saves' own status GUI** is never saved.

## 4. Reading properties

For each instance and each property, the first source that answers wins:

1. **`getproperties(instance)`**: one bulk read per instance, when the executor has it.
2. **The engine serializer**, for properties marked NotScriptable, when that instance was serialized.
3. **A normal read**, `instance[property]`. A property that fails 64 times in a row and never succeeds stops being tried.
4. **`gethiddenproperty`**.
5. **The engine serializer for any property**, for example one locked behind a capability, such as `SurfaceAppearance.TexturePackContent`.
6. **A fallback computed from what scripts can read**, for example:

| Property | Computed from |
|---|---|
| `AttributesSerialize` | `GetAttributes()`, encoded in Roblox's attribute format |
| `Tags` | `CollectionService:GetTags()` |
| `MaterialColors` | `Terrain:GetMaterialColor()` |
| `WeldConstraint.CFrame0` | `Part0.CFrame:ToObjectSpace(Part1.CFrame)` (exact for constraints created at runtime) |
| `Part0Internal` | `Part0` |
| `size` | `Size` |
| `WorldPivotData` | `WorldPivot` |

### The engine-serializer reader

`SerializationService:SerializeInstancesAsync(list)` returns the engine's own binary model of the instances. Sleepy Saves parses it with a built-in reader: chunk headers, LZ4 blocks, interleaved integers, rotated floats, CFrame rotation ids, SharedStrings and so on. That's how it gets the exact bytes of union geometry (`ChildData2`, `SolidMeshHolder`), mesh physics data, terrain `SmoothGrid`, curve keys, wrap data and more.

- **When the call is blocked** at the current identity, Sleepy Saves retries once at identity 8 (`setthreadidentity`).
- **Batches of `OracleBatch` instances.** A batch never holds an instance together with one of its ancestors. Otherwise the descendant would be written inside its ancestor, and the root count would no longer match.
- **Checking the result.** Each root's Name must match what was asked for. A mismatched batch is split in half and retried, down to single instances.
- **Which instances:** only those in `OracleClasses`, because everything else is readable normally.

## 5. Writing the file

### Binary (`.rbxl` / `.rbxm`)

The writer produces the same format Studio saves:

- the `<roblox!` header
- a `META` chunk (`ExplicitAutoJoints`)
- `SSTR` for shared strings
- one `INST` chunk per class (the service flag on place roots)
- one `PROP` chunk per class and property, with values in the type's column encoding
- `PRNT` for the hierarchy
- `END`

Each chunk is compressed when that makes it smaller. With zstd (the default), that goes through EncodingService, and Roblox tells it apart from LZ4 by its magic number. Otherwise Sleepy Saves uses the executor's `lz4compress`, or its own Luau LZ4. The engine-serializer reader handles both kinds of chunk. It supports every property type Studio writes, including refs, OptionalCFrame, Font, Content, NetAssetRef, PhysicalProperties, Int64 and SharedString.

Instances that couldn't give a value for some property get the class default, or the type's zero value, so every column is complete.

### Checking the file on disk

"Saved" with a file of 1 KB or 32 bytes was the most reported saveinstance bug. The executor's `writefile` cut the file off and nothing noticed. Sleepy Saves reads every file back, in both formats, and checks its length, its `<roblox` start and its `</roblox>` end. When the check fails, it writes the file again in other ways, checking after each one:

1. one `writefile` instead of `appendfile` pieces
2. `appendfile` pieces of 1 MB, then 64 KB, then 8 KB
3. for a binary file, the same again as XML (for executors whose `writefile` stops at the first NUL byte)

If none of them gives a complete file, the status line says so and `result.incomplete` is set. It never says "done" over a broken file.

### XML (`.rbxlx` / `.rbxmx`)

Standard Roblox XML. Two details:

- Text containing `]]>` is escaped instead of put in CDATA, because Roblox reads only the first CDATA section.
- `-0` is kept as `-0`.

### Both formats

- With `appendfile`, output is written in `FlushBytes` pieces as it's produced. Without it, the file is built in memory and written once.
- Both formats were checked by loading them back into Studio and comparing every value through the engine (see [BENCHMARK.md](../BENCHMARK.md)).

## 6. Scripts

All scripts are handled before writing starts, so progress can be shown and the cache saved even if writing fails.

1. **Use what's already known.** A source given in `SourceCache` is used as it is. With `RecoverScriptsFromAssets = "prefer"`, the published source comes first (step 6).
2. **Get the bytecode** (`getscriptbytecode`, at most `BytecodeTimeout` seconds).
   - A server `Script` with no bytecode on the client is marked as server-only.
   - Empty bytecode is marked as not loaded.
2. **Pick a key.** It's `getscripthash`, else the bytecode itself in memory, or md5 of the bytecode on disk. Scripts with the same key are decompiled once, and threads working on the same script wait for each other.
3. **Check the disk cache**, `SleepySaves/decompile-cache/<placeId>.json`. It answers even with `Decompile = false`, or on an executor without `decompile`.
4. **Decompile** with the executor's `decompile`, under `DecompileTimeout`. At most `DecompileThreads` calls run at once.
   - **Crash guard:** before each call, the script's key goes into `decompile-cache/<placeId>.inflight.json`, and the file is cleared once the scripts are done. A key still there at the next start crashed the game. That script isn't given to the executor's decompiler again (`RetryCrashedScripts` overrides this), and the decompile cache remembers it.
   - Output that is only comments mentioning a failure ("failed", "error", "unsupported", ...) counts as a failure.
   - So does empty output for real bytecode.
   - Messages about the bytecode version ("Bytecode version (12) unhandled") are counted. With three or more, Sleepy Saves says the decompiler is too old for this game and points to the web fallback.
5. **Web fallback**, with `WebDecompile`: the failed script's bytecode goes to the web decompiler.
   - So does a script the executor decompiled with some functions stubbed out (Wave writes `error("irreducible bytecode cannot be decompiled safely")` in their place). The version with fewer stubs is kept, so this can't make a script worse. On a real game that was 352 of 1,568 scripts.
   - It's sent base64-encoded, so executors whose `request` cuts binary bodies still work.
   - A shared limiter keeps to the service's limits (requests per minute, requests at once). A 429's `Retry-After` pauses every thread.
   - A 401 or 403 stops all sending, and so do 8 timeouts or server errors in a row.
   - With `"prefer"`, the web goes first and the executor is the backup.
6. **Published source.** When a script's model came from a published asset (`SourceAssetId` on the script or an ancestor), Sleepy Saves loads that asset. It uses `InsertService:LoadLocalAsset`, or `game:GetObjects`, and finds the same script in it by class and name, from the asset's root down. That source is used:
   - for server Scripts, whose code never reaches the client otherwise
   - for scripts that couldn't be decompiled
   - with `"prefer"`, for every script it covers

   The source's first line names the asset and says that changes made after publishing aren't included. At most `MaxAssetLoads` assets are loaded, within `AssetBudgetSeconds`.
7. **If everything failed**, the script's source is a comment saying why, plus the bytecode in base64 (`SaveBytecode`).
8. **Save new results** to the disk cache. That happens every 10 seconds while decompiling as well, so a crash keeps the scripts already done.

## 7. Animations

Every `Animation.AnimationId` found while building the tree is collected. `KeyframeSequenceProvider:GetKeyframeSequenceAsync(id)` then loads up to `MaxAnimations` of them, and the results go to `SleepySaves/Animations` so the animations can be edited in Studio. Private animations only load for accounts that can access them.

## 8. Terrain

- **SmoothGrid readable** (from `gethiddenproperty` or the engine serializer): the terrain is saved exactly.
- **SmoothGrid unreadable:** Sleepy Saves reads the voxels with `Terrain:ReadVoxels` over the map's bounds (`TerrainBounds`, or the parts' bounds plus `TerrainScanPadding`) and stores them base64-encoded in `SleepySaves/TerrainVoxels`, with a `Rebuild` module. In Studio, `require(game.ServerStorage.SleepySaves.TerrainVoxels.Rebuild)()` writes the terrain back. This round trip was checked in Studio with 0 voxel differences.

## 9. After writing

1. **`report.json`** records counts per class, script stats, the streaming summary, serializer stats, web-decompiler stats, where the API dump came from and the seconds per phase (`timings`, also printed as `Time: ...`). Its `problems` section lists:
   - every script that failed, with the reason
   - every property no source could read, with how many instances it affected
   - skipped crashed scripts
   - the previous run's crash
   - any write problem
2. **`assets.json`** lists every asset id found, how often it's used, and in which properties.
3. **The native copy**, with `NativeCopy` and an executor that has `saveplace` + `SaveInstanceOptions` (Volt), is saved next to Sleepy Saves' file as `... native.rbxl`.
4. **`Callback(result)`** runs (fields in [OPTIONS.md](OPTIONS.md#callback-result)).
5. **Clean-up.** The anti-idle connection and the streamed-out listener are disconnected, rendering comes back on (`BoostFPS`), and `last-run.json` is marked finished.

## 10. Where the time goes

This is the whole 66k-instance place in Studio, binary, with decompiling stubbed. The numbers come from `result.timings`.

| | zstd (default) | LZ4 in Luau |
|---|---|---|
| total | 3.3 s | 5.0 s |
| reading hidden properties (engine serializer) | 1.2 s | 1.2 s |
| writing | 1.8 s | 3.4 s |
| of which: compression | 0.34 s | 1.9 s |
| file | 6.2 MB | 12.3 MB |

Before zstd, compression was the largest part of a save. 77% of it was a single 46 MB chunk of ModuleScript source.

I first tried to speed up the Luau LZ4 compressor: a shared hash table instead of one per chunk, a cheaper hash, and indexing a second position per match. In Lune, on the chunks of a real save, every variant was within noise of the original. EncodingService's zstd removed the problem instead: it's native everywhere, about 6 times faster here, and the file is half the size.

## 11. Tests

`tests/run.lune.luau` runs Sleepy Saves outside Roblox.

- **`tests/env.luau`** loads `sleepysaves.luau` in Lune, with rbx-dom instances as the game. It fills in the few engine methods Sleepy Saves calls that Lune doesn't have: `HttpService:JSONEncode` and `JSONDecode`, `CollectionService:GetTags`, `game:IsLoaded`, `game:HttpGet` and a few more. It also adds a "decompiler" that returns each script's real source.
- **Round trips:** each saved file goes back through `roblox.deserializeModel` or `deserializePlace`. That's rbx-dom's reader, written separately from Sleepy Saves' writer. The test pairs instances by position in the tree and compares every property Sleepy Saves saves, plus attributes and tags.
- **Where rbx-dom and Roblox differ, the tests follow Roblox:**
  - Roblox keeps `Decal.Texture` and `TextureContent` linked; rbx-dom doesn't, so the test sets both.
  - rbx-dom stores CFrame properties with a small rounding loss. `WeldConstraint.CFrame0` is therefore checked against the formula Roblox uses.
  - When it reads a file, rbx-dom moves legacy asset properties to their Content versions; the asset ids are compared across that rename.

The Studio side lives in `bench/` (the engine comparison in [BENCHMARK.md](../BENCHMARK.md)) and `tests/options.studio.luau`.
