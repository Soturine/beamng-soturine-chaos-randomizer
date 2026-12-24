# Dogfood of Assertiva and Derivanta-Engine - v0.8.0

Run on 2026-12-24 against v0.7.12 (`fccc561`) and the v0.8.0 branch. Both tools
ran from separate clones and environments, read-only on this project. Neither is
a dependency of the mod, its CI or its ZIP.

Machine-readable form: [DOGFOOD_v0.8.0.json](DOGFOOD_v0.8.0.json).

## Versions

| Tool | Revision used | After the fixes below |
| --- | --- | --- |
| Assertiva 1.3.7 | `bbaa5b1` | `ef2367f` |
| Derivanta-Engine 0.1.0 | `e0e9d81` | `b8d92d6` |

## What the tools gave this release

| Tool | Finding | Verdict | Result here |
| --- | --- | --- | --- |
| Assertiva | `FALSE_GREEN_CANDIDATE` in `test_beamng_api_boundary`: every assertion is inside a filtered loop | Accepted. In v0.7.12 it had been rejected because a planted defect was caught; the loop could still pass by reading no file | The test now fails when it reads too few files. The finding is gone |
| Derivanta-Engine | seven unreferenced Lua symbols | Confirmed with a whole-repository name search | Removed |
| Assertiva | `CI_ONLY_CHECK`, `LOCAL_CHECK_POSSIBLY_RUN_BY_CI_SCRIPT`, `CI_TESTS_RUN_THROUGH_SCRIPT`, `UNCLASSIFIED_VERIFICATION` | True and expected: CI calls `tools/verify.py`, and byte identity across systems only exists in CI | None |
| Assertiva | `ARTIFACT_LINEAGE_UNKNOWN` | Partly valid: the manifest ties hash and commit, but the tool does not read it | Checked by hand after publishing |

The faults that mattered most to players were found by neither tool but by
running the game. Static reading cannot show that BeamNG returns its iterator
values in another order.

## What this project gave the tools

| Tool | Defect found in use | Fix | State |
| --- | --- | --- | --- |
| Assertiva | A project with 142 Lua files was reported as JavaScript (40 of 57 counted files) | [#49](https://github.com/Soturine/Assertiva/pull/49) | Merged; rerun here reports `Lua 142/199` |
| Assertiva | `--python .venv/Scripts/python` refused on Windows without `.exe` | same pull request | Merged |
| Derivanta-Engine | Splitting the Lua suite into one module per domain produced 484 false "unreferenced export" findings | pull request 32, private repository | Merged; rerun here went from 507 to 21 findings, and to 14 once the dead code was removed |

Both fixes have tests that fail before and pass after, plus controls that must
keep their result. Neither tool was tagged or released.

## Earlier feedback, checked again

From the v0.7.12 list (`AXR` numbers of Assertiva's own intake):

| Item | Now |
| --- | --- |
| AXR-01 Lua as a language | Fixed by this session |
| AXR-02 all Lua cases counted as one test | Solved on this side: the suite writes one JUnit case per Lua case; Assertiva imported 491 as `EXTERNAL_UNVERIFIED`, which is the right label |
| AXR-03, 04, 06 `verify` said to be absent from CI | No longer reported |
| AXR-05 repeated script | No longer reported |
| AXR-07 false green | Accepted and fixed here |
| AXR-08, 09, 10 | Still reported, correctly |
| AXR-13 `PIP_NO_BUILD_ISOLATION=0` breaks installation | Reproduced; it comes from the machine, and Assertiva documents it |
| AXR-14 path without `.exe` | Fixed by this session |
| AXR-11, 12 | Not checked again |

## Gates

| Repository | Gate | Result |
| --- | --- | --- |
| Assertiva | ruff, repository validation, fast suite | 1,503 passed, 8 skipped; CI green |
| Derivanta-Engine | `tools/verify.py` | passed on the second run. The first failed on one long line in the new test and on a temporary folder this machine cannot read |

No change was needed in the Derivanta Framework.

## Not done

Mutation testing of the mod (no Lua support), a semantic review attached to the
Assertiva run, and an independent review of the two fixes: author and reviewer
were the same session.
