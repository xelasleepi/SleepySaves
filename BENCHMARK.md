# Sleepy Saves vs the community saveinstance

*Sleepy Saves was called SSI until 1.4.0; the older results below were measured under that name.*

Measured 2026-11-27 in Roblox Studio, on the same place, the same objects and in the same session. Section 2 was re-run with Sleepy Saves 1.3.0 on 2026-11-28, with the same result: 35,154 / 35,160 values, the same six misses, and an 85 KB file.

- **Sleepy Saves**: `sleepysaves.luau` 1.2.0 (this repo; section 2 re-checked with 1.3.0). It was written by an AI (Claude, by Anthropic), and so were this benchmark and its scripts.
- **Fork**: `verysigmapro/UniversalSynSaveInstance-With-Save-Terrain`, `saveinstance.luau`, 3,487 lines. This is the file the old config loaded. The original `luau/UniversalSynSaveInstance` repo on GitHub returns 404. USSI itself continues at [codeberg.org/phoriah/UniversalSynSaveInstance](https://codeberg.org/phoriah/UniversalSynSaveInstance), and that version is much newer than this fork; this page doesn't measure it yet.

## 1. Does it start?

The fork can't run as shipped:

- Line 89 does `loadstring(game:HttpGet(".../luau/SomeHub/main/UniversalMethodFinder.luau"))()` with no `pcall`. That URL returns 404, so the script errors before it saves anything.
- It also needs `luau/SomeHub/main/RequireOnlineModule.luau` (404) for sha384, unless the executor has `crypt.hash`.

Sleepy Saves downloads one file, the Roblox API dump. It caches the dump and falls back to ReflectionService when the download fails.

To test the fork's saving code anyway, the benchmark replaces those downloads with local stubs (`bench/pack_fork.lune.luau`, which only rewrites the `HttpGet` calls). The rest of the fork is unchanged.

## 2. Fidelity

### How it was measured

**Objects**: 807 instances.

- A 41-instance folder that covers every value type: refs, rotated CFrames, Motor6D and WeldConstraint, a union made in place, attributes of all kinds, tags, custom physical properties, sequences, a Font, int64, `]]>` inside strings and scripts.
- A real 764-instance map chunk: 295 MeshParts, 121 Parts and 69 Models.

**Method**:

1. Both tools save the objects.
2. The output is loaded back into Studio.
3. For every instance, a childless engine `Clone()` of the original and of the copy goes through `SerializationService:SerializeInstancesAsync`.
4. Every property column is compared byte for byte. That gives 35,160 values, hidden ones included: mesh and physics data, union geometry, tags and attributes.

Both tools ran without `gethiddenproperty`. Decompiling was stubbed to return each script's real source.

### Results

| | Sleepy Saves binary (default) | Sleepy Saves XML | Fork (XML only) |
|---|---|---|---|
| Values identical to the original | **35,154 / 35,160 (99.98%)** | **35,154 / 35,160 (99.98%)** | 33,427 / 35,160 (95.07%) |
| Engine columns identical | 850 / 857 | 850 / 857 | 835 / 857 |
| File size | **85 KB** | 1.8 MB | 956 KB |
| Time | 0.45 to 0.6 s | 0.55 to 0.6 s | 0.18 s |

The fork is faster on a small model because it skips the engine-serializer pass, which is what recovers the data it loses below. Most of Sleepy Saves' time here is parsing the 8.5 MB API dump. On the whole place, Sleepy Saves is several times faster (section 3).

**What the fork loses (1,733 values):**

- **Union geometry.** `ChildData2`, `SolidMeshHolder` and `PhysicalConfigData` come back empty, so a union made in place has no shape after loading.
- **CollectionService tags** on 294 of 295 MeshParts, and on the tagged test Part.
- **MeshPart physics data** (`UnscaledVolume`, inertia, center of mass, `InertiaMigrated`) on 261 to 295 of 295 MeshParts. Mass and center of mass differ after loading.
- **`WeldConstraint.CFrame0`.** Welded parts snap together on load.
- **One part's `CustomPhysicalProperties`.**
- **Script sources** get the fork's own header prepended. This isn't data loss, but the source no longer matches.

**What Sleepy Saves misses (6 values):** all six are on one synthetic, empty `MeshPart` (no mesh). The engine recomputes its NaN mass data on load, which would happen with any saver.

With an exact `gethiddenproperty` emulation, Sleepy Saves scores the same 99.98%.

The fork couldn't be given the same advantage. Its save function sets `gethiddenproperty = nil` at line 2010 (`if OPTIONS and gethiddenproperty then`, which is always true), so even on an executor it reads hidden properties only through `UGCValidationService:GetPropertyValue`. That call is blocked in Studio. When I emulated just that call, the fork aborted silently at line 2789: it then reads the same property from a default instance without `pcall`, and that read needs the same capability. On an executor where `GetPropertyValue` works, the fork may recover some of the hidden values above. This benchmark can't show how many.

## 3. Whole place

The whole 66k-instance place, in the same minute, with decompiling stubbed for both. The fork got a zero-cost script hash, so its time isn't inflated by Luau hashing.

| | Sleepy Saves binary | Sleepy Saves XML | Fork |
|---|---|---|---|
| Time | **10.6 s** | **6.3 s** | 48.2 s |
| Size | **12.4 MB** | 118.3 MB | 85.8 MB |
| Instances | 66,082 | 66,082 | 64,499 |

- Sleepy Saves' XML is bigger than the fork's because Sleepy Saves writes every property and also keeps non-Archivable instances (1,583 more instances here).
- Binary takes longer than XML in Studio because the LZ4 compressor runs in Luau there. Executors with `lz4compress` do that part natively.

## 4. Features (from the fork's source, not its docs)

| | Sleepy Saves | Fork |
|---|---|---|
| Starts today | yes | no (dead SomeHub dependency) |
| Output | binary .rbxl (LZ4) or XML, checked by reading back | XML only |
| Streaming force-load | yes, plus parts that stream back out are kept | none (0 `RequestStreamAroundAsync` calls) |
| Hidden properties | getproperties, gethiddenproperty, the engine serializer, scriptable fallbacks | UGCValidationService only (gethiddenproperty is disabled during saves) |
| Union, mesh and terrain data through SerializationService | yes | no |
| Decompiling | executor, an optional web fallback (luacid.dev), disk cache, threads, timeout | executor, timeout, cache within one run |
| Hidden scripts (required, then parented to nil or destroyed) | getnilinstances, getinstances, getloadedmodules, getrunningscripts, getscripts | getnilinstances |
| Animations | recovers KeyframeSequences | no |
| Terrain without SmoothGrid access | voxel dump plus a rebuild module | no |
| Scripts-only save | only the path to each script | the whole top-level tree around each script (its source has a TODO for the path-only version) |
| USSI's snippet and option names | yes (`saveinstance.luau`, case-insensitive, unknown names reported) | yes (unknown names ignored silently) |

## Reproducing it

The scripts are in `bench/`, and [bench/README.md](bench/README.md) has the step-by-step:

1. `pack_module`, `pack_dump` and `pack_fork` (run with Lune) turn the scripts into `.rbxm` files to import into ServerStorage.
2. `1_build_testset.luau` builds the test objects. It picks the map chunk from the open place.
3. `2_create_harness.luau` creates the comparison helpers.
4. `3_run_both.luau` runs both tools.
5. Export the `SSI_Stash*` folders, rebuild the XML files with `unstash`, and import them under `ServerStorage.SSI_ImpFork` and `SSI_ImpOurs`.
6. `4_compare.luau` prints the per-value results.

## A real game on Wave, against the current USSI

On 2026-11-28 both saved the same game (place 117316454635032) on Wave 1.6.3: the current USSI from Codeberg with every option that adds content, and Sleepy Saves 1.3.0 (then called SSI) with the same. They ran 18 minutes apart in different servers, so the players and some runtime objects differ. The files were read back with rbx-dom in Lune.

| | Sleepy Saves 1.3.0 | USSI (Codeberg) |
|---|---|---|
| File | 10.2 MB | 19.7 MB |
| Instances | 241,561 | 72,883 |
| Recovered animations (KeyframeSequences) | **87** (5,991 keyframes) | 0 |
| Scripts with decompiled code | 1,561 | 1,561 |
| Functions Wave's decompiler stubbed out | 690 in 352 scripts | 690 in 352 scripts |
| Unions with geometry | 2 of 294 | 2 of 294 |
| UI in StarterGui | none (it was in `SleepySaves/PlayerGui`) | none (it was in `Players/<you>/PlayerGui`) |
| Other players' tools | 1 | 14 |
| Streaming pass | 224 requests, 32 parts more, 66 streamed-out parts kept | none |

- **Animations** are most of the difference in instances: Sleepy Saves recovered the KeyframeSequences of the animations the game had loaded. USSI saved the 185 Animation objects with their ids only, and those don't play in Studio for anyone but their owner.
- **The file is half the size** because USSI puts every script's bytecode in its source. Sleepy Saves only does that for scripts it couldn't decompile.
- **Scripts are the same**, because both used Wave's decompiler.
- **Unions:** Wave's `gethiddenproperty` can't read `SolidMeshHolder`, and SerializationService didn't answer on Wave, so both lost the shapes. Sleepy Saves listed the 250 unions it couldn't read.

Fixed in 1.4.0 after this comparison: the UI the game hands out at runtime now goes into StarterGui (`LocalPlayerToStarter`); other players' tools and `leaderstats` are saved (`SaveOtherPlayers`); scripts with stubbed-out functions go to the web decompiler when it's on; and Roblox's runtime services (`Stats`, `ScriptContext`, ...) are left out.
