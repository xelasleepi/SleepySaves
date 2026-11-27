# How SSI works

All of SSI is one file, `ssi.luau` (about 4,900 lines, no runtime dependencies besides the API dump). This page follows a save from start to finish.

## 1. Start-up

1. **Wait for the game.** SSI waits up to 30 s for `game:IsLoaded()`, then shows the status label and logs which executor functions it found.
2. **Find executor functions.** Each function is looked up under its common names (`getgenv()` first, then the global environment), so the same file runs on different executors.
3. **Test `gethiddenproperty`.** It has to return a boolean for `workspace.StreamingEnabled`. Some executors crash or return junk; on those it isn't used.
4. **Pick fast versions where possible.** The executor's `base64encode`, `crypt.hash` (md5) and `lz4compress` are used only after they pass a known-answer test. The compressor's output must also decompress back to the input. Otherwise SSI uses its built-in Luau versions.
5. **Load the API dump.** SSI reads the cached `SSI/api-dump-<version>.json`, else downloads it from `ApiDumpURLs`. If both fail, it uses `ReflectionService:GetPropertiesOfClass`. The dump decides which properties of each class are saved: those whose serialization is both `CanSave` and `CanLoad`. A short list of hidden properties that matter is added on top, because the dump hides them (`AttributesSerialize`, `Tags`, `WorldPivotData`, `Part0Internal`, MeshPart physics data, ...).
6. **Probe the engine serializer.** SSI serializes a test Part with `SerializationService:SerializeInstancesAsync` and parses the result. If that works, the serializer becomes a source of hidden properties (section 4).

## 2. Streaming pass

This runs only when `Workspace.StreamingEnabled` is on and `ForceStreaming` is set.

1. **Raise the stream radius.** SSI tries to raise `StreamingTargetRadius` and `StreamingMinRadius` on the client. The server still decides what it actually sends.
2. **Start catching streamed-out parts.** A `DescendantRemoving` listener records the parent of everything that leaves Workspace.
3. **Request points.** Each pass takes the bounds of every loaded part, lays a grid over them (`StreamStep`, 1 to 4 height layers), and calls `RequestStreamAroundAsync` at each new point, nearest first.
   - The bounds are measured again every pass, so the covered area grows as more of the map loads.
   - The passes stop when a pass adds no parts, or when `MaxStreamRequests`, `StreamBudgetSeconds` or `MaxStreamPasses` is reached.
4. **Keep what left.** Parts that streamed back out during the pass go back under their old parent in the saved tree. Parts whose parent is gone too go to `SSI_Saved/StreamedOut`.

With `SafeMode`, SSI kicks the local player at this point. The client keeps everything it has in memory, nothing streams out any more, and server-side checks can't react to the rest of the save.

## 3. Building the tree

In place mode the roots are the normal place services: Workspace, Lighting, ReplicatedStorage, StarterGui, StarterPlayer, SoundService, Teams, MaterialService and so on.

- **Services in `IgnoreList`** are left out.
- **Unknown services** go into `SSI_Saved/Service_<name>`.
- **Players.** `Player` objects aren't saved, and neither are other players' characters unless `SavePlayerCharacters` is on. Your own PlayerGui and PlayerScripts go to `SSI_Saved`.
- **Classes Studio can't create** (Player, PlayerGui, PlayerScripts, PlayerMouse, AnimationTrack, ...) are written as Folders wherever they turn up, with their children intact.
- **`SSI_Saved`** collects the extras:

| Folder | Contents |
|---|---|
| `PlayerGui`, `PlayerScripts`, `Backpack`, `StarterGear` | your client's live copies. Roblox's own defaults (PlayerModule, chat, Freecam, ...) are skipped unless the game ships its own. |
| `NilInstances` | everything parented to nil (next section) |
| `StreamedOut` | parts that streamed out and had no saved parent |
| `Animations` | recovered KeyframeSequences (section 7) |
| `TerrainVoxels` | the voxel dump, only when SmoothGrid couldn't be read (section 8) |
| `Extra` | `ExtraInstances` |
| `README` | a ModuleScript with notes and the run info |

If ServerStorage isn't saved, `SSI_Saved` gets a ServerStorage of its own.

### Nil instances and hidden scripts

A common anti-saveinstance trick is to `require` a module, or start a script, and then parent it to nil or destroy it. The code keeps running, but it's no longer in the tree. SSI collects nil roots from several places:

1. `getnilinstances()`, or `getinstances()` filtered to nil parents.
2. `getloadedmodules()`, `getrunningscripts()` and `getscripts()`. For each script, SSI walks up to its top ancestor. If that isn't `game`, the whole detached tree is saved.

Some cases are handled specially:

- **Classes that must have a certain parent** to load get a wrapper, so they still load in Studio: an Attachment or Bone gets a Part, an Animator gets an AnimationController, a BaseWrap gets a MeshPart, and an AdPortal gets a Part.
- **The executor's own `gethui()` container** is often nil-parented too, and it's never saved.
- **SSI's own status GUI** is never saved.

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

`SerializationService:SerializeInstancesAsync(list)` returns the engine's own binary model of the instances. SSI parses it with a built-in reader: chunk headers, LZ4 blocks, interleaved integers, rotated floats, CFrame rotation ids, SharedStrings and so on. That's how it gets the exact bytes of union geometry (`ChildData2`, `SolidMeshHolder`), mesh physics data, terrain `SmoothGrid`, curve keys, wrap data and more.

- **When the call is blocked** at the current identity, SSI retries once at identity 8 (`setthreadidentity`).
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

Each chunk is LZ4-compressed when that makes it smaller. It supports every property type Studio writes, including refs, OptionalCFrame, Font, Content, NetAssetRef, PhysicalProperties, Int64 and SharedString.

Instances that couldn't give a value for some property get the class default, or the type's zero value, so every column is complete.

After writing, the file is read back. If its length or header is wrong (some executors' `writefile` stops at the first NUL byte), SSI deletes it and writes XML instead.

### XML (`.rbxlx` / `.rbxmx`)

Standard Roblox XML. Two details:

- Text containing `]]>` is escaped instead of put in CDATA, because Roblox reads only the first CDATA section.
- `-0` is kept as `-0`.

### Both formats

- With `appendfile`, output is written in `FlushBytes` pieces as it's produced. Without it, the file is built in memory and written once.
- Both formats were checked by loading them back into Studio and comparing every value through the engine (see [BENCHMARK.md](../BENCHMARK.md)).

## 6. Scripts

All scripts are handled before writing starts, so progress can be shown and the cache saved even if writing fails.

1. **Get the bytecode** (`getscriptbytecode`).
   - A server `Script` with no bytecode on the client is marked as server-only.
   - Empty bytecode is marked as not loaded.
2. **Pick a key.** It's `getscripthash`, else the bytecode itself in memory, or md5 of the bytecode on disk. Scripts with the same key are decompiled once, and threads working on the same script wait for each other.
3. **Check the disk cache**, `SSI/decompile-cache/<placeId>.json`. It answers even with `Decompile = false`, or on an executor without `decompile`.
4. **Decompile** with the executor's `decompile`, under `DecompileTimeout`. At most `DecompileThreads` calls run at once.
   - Output that is only comments mentioning a failure ("failed", "error", "unsupported", ...) counts as a failure.
   - So does empty output for real bytecode.
5. **Web fallback**, with `WebDecompile`: the failed script's bytecode goes to the web decompiler.
   - It's sent base64-encoded, so executors whose `request` cuts binary bodies still work.
   - A shared limiter keeps to the service's limits (requests per minute, requests at once). A 429's `Retry-After` pauses every thread.
   - A 401 or 403 stops all sending, and so do 8 timeouts or server errors in a row.
   - With `"prefer"`, the web goes first and the executor is the backup.
6. **If everything failed**, the script's source is a comment saying why, plus the bytecode in base64 (`SaveBytecode`).
7. **Save new results** to the disk cache.

## 7. Animations

Every `Animation.AnimationId` found while building the tree is collected. `KeyframeSequenceProvider:GetKeyframeSequenceAsync(id)` then loads up to `MaxAnimations` of them, and the results go to `SSI_Saved/Animations` so the animations can be edited in Studio. Private animations only load for accounts that can access them.

## 8. Terrain

- **SmoothGrid readable** (from `gethiddenproperty` or the engine serializer): the terrain is saved exactly.
- **SmoothGrid unreadable:** SSI reads the voxels with `Terrain:ReadVoxels` over the map's bounds (`TerrainBounds`, or the parts' bounds plus `TerrainScanPadding`) and stores them base64-encoded in `SSI_Saved/TerrainVoxels`, with a `Rebuild` module. In Studio, `require(game.ServerStorage.SSI_Saved.TerrainVoxels.Rebuild)()` writes the terrain back. This round trip was checked in Studio with 0 voxel differences.

## 9. After writing

1. **`report.json`** records counts per class, script stats, the streaming summary, serializer stats, web-decompiler stats and where the API dump came from.
2. **`assets.json`** lists every asset id found, how often it's used, and in which properties.
3. **The native copy**, with `NativeCopy` and an executor that has `saveplace` + `SaveInstanceOptions` (Volt), is saved next to SSI's file as `... native.rbxl`.
4. **`Callback(result)`** runs (fields in [OPTIONS.md](OPTIONS.md#callback-result)).
5. **Clean-up.** The anti-idle connection and the streamed-out listener are disconnected.
