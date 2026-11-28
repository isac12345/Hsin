# HSIN v6: APK <-> module contract / Kontrak APK <-> modul

Status: draft for the module agent. The v6 APK (C++ UI, `release/v6-beta`) calls the module only through
`hsinctl` (via root `su`), exactly like v5. Everything below that is marked **NEW** does not exist in the
module yet; the APK already calls it and shows the matching control greyed out
("Tidak tersedia di HP atau modul ini") until the module reports the capability.

APK v6 (UI C++) memanggil modul hanya lewat `hsinctl`, sama seperti v5. Butir bertanda **NEW** belum ada di modul.
Kontrol-nya otomatis abu-abu sampai modul melaporkan kemampuannya.

## 1. Capabilities / Kemampuan

`hsinctl tweak list` must print `HAS_<NAME>=0|1` lines. The APK lowercases the name and gates the row.

| Line | Gates (row in Setting) | Status |
|---|---|---|
| `HAS_VM=1` | Swap use, vfs cache, dirty ratio | **NEW** |
| `HAS_RA=1` | Storage read-ahead | **NEW** |
| `HAS_CPUCAP=1` | Per-game CPU max (Suhsin game sheet) | **NEW** |
| `HAS_THERMALOFF=1` | Disable thermal | **NEW** |
| `HAS_VULKAN=1` | Vulkan renderer chip in game sheet | **NEW** |
| `HAS_CPUIDLE`, `HAS_TRIP`, `HAS_BYPASS`, `HAS_TURBO`, `HAS_LED`, `HAS_AUDIO_MIXER`, `HAS_MALI`, `HAS_STOPCHG` | existing rows | exists |
| `mglru status` -> `supported=1` | MGLRU | exists |

Rows without a reported capability use the default in the APK catalogue (`catalog.cpp`): VM, RA, CPUCAP,
THERMALOFF, MGLRU default **off** (greyed), all others default **on**.

## 2. New tweak keys / Kunci tweak baru

`hsinctl tweak set <key> <value>`, `tweak unset <key>` (unset = back to default / follow mode), and the
current value in `tweak list` as `<key>=<value>`. All values match `^[A-Za-z0-9._:-]+$`.

| Key | Values | Meaning | Status |
|---|---|---|---|
| `vm_swappiness` | 30, 40, 60, 100 | `/proc/sys/vm/swappiness` | **NEW** |
| `vm_vfs` | 50, 100, 150 | `vfs_cache_pressure` | **NEW** |
| `vm_dirty` | 10, 20, 30 | `dirty_ratio` | **NEW** |
| `io_readahead` | 128, 512, 1024, 2048 (KB) | `read_ahead_kb` on the main block device | **NEW** |
| `thermal_off` | 0, 1 | release/restore the kernel thermal limiter | **NEW** |

Rule: the original value must be saved before the first change and restored by `unset`, `tweak reset`,
and `restore`. A value written by a game profile must not overwrite the user's choice.

## 3. Per-game options / Opsi per game

- `gamefx set <pkg> cpu <20..100>` and `gamefx get <pkg>` returning `cpu=<n>` (percent of max CPU
  frequency while that game runs). **NEW**. The APK only shows this control in Suhsin mode and when `HAS_CPUCAP=1`.
- `game add <pkg> <fps-list> adapt|performance` sets the per-game mode: `adapt` = Hsin (automatic),
  `performance` = Suhsin (manual limits, Overdrive while the game runs). exists.
- `gamefx set <pkg> downscale <off|0.xx>`, `gamefps set <pkg> <10..240|off>`,
  `gamerender set <pkg> default|skiagl|skiavk`. exists.
- `game launch <pkg>` must apply the per-game mode and limits before starting the game. exists.

## 4. Unchanged / Tidak berubah

`profile`, `ovd start|stop`, `status`, `conf`, `flags`, `games`, `sessions`, `freeze`, `charge`, `trim`,
`mglru`, `framepacing`, `rec`, `logexport`, `tweak list/set/unset/reset`. The floating panel is untouched
in this phase.
