# BeamNG Repository Submission Preparation

This is a preparation checklist, not evidence of submission or approval. A GitHub Experimental prerelease is not BeamNG Repository approval or a stable-support claim.

## Proposed listing

- **Title:** Soturine's Chaos Randomizer
- **Short name:** Chaos Randomizer
- **Author:** Soturine
- **Version candidate:** `0.6.4` or later, only after the live promotion gate
- **Tagline:** Seeded vehicle randomization with bounded Vehicle DNA capture, compatibility reports, and restoration.
- **Category:** UI Apps / Gameplay (choose the closest current Repository category at submission time)
- **License:** Apache License 2.0

Suggested description:

> Choose a complete installed configuration with Random Car, scramble the current vehicle through BeamNG-reported compatible slots, or run the complete post-spawn pipeline with Full Random. Save a bounded Vehicle DNA snapshot, inspect compatibility, restore verified available data, or replay a supported generator seed. Includes stable-target diagnostics, localized/total rollback, recovery, and Undo. Protect Critical Parts is a conservative metadata safeguard, not a drivability guarantee.

## Blocking work before submission

- Complete all applicable cases in [Testing](TESTING.md), including normal ZIP installation in a clean 0.38 profile.
- Resolve all console errors attributable to the mod.
- Validate official vehicles plus representative config, vehicle, part, wheel, Automation, trailer, prop, electric, multi-differential, and externally mounted mods with permission-safe test content.
- Confirm UI layout, overflow, keyboard focus, common scaling, and app-selector preview.
- Capture representative original screenshots with no private/paid content.
- Confirm the supported BeamNG version immediately before upload.
- Pass the restart persistence, corruption recovery, Exact/Compatible restore, import/export, and multi-PC beta gate in [Multi-PC Testing](MULTI_PC_TESTING.md).
- Review current Repository rules, allowed categories/tags, image dimensions, file-size limits, and moderation requirements.
- Do not submit the 0.6.4 candidate while its 110 live cases remain Pending.

## Package checklist

- [ ] Build with `python tools/package_mod.py`.
- [ ] Validate with `python tools/validate_package.py`.
- [ ] Install the exact generated ZIP without extracting it.
- [ ] Confirm `lua/`, `ui/`, and `settings/` are ZIP roots.
- [ ] Confirm no `.git`, `.github`, `docs`, `tests`, `tools`, `dist`, caches, logs, or machine paths are present.
- [ ] Confirm `LICENSE`, `NOTICE`, and `VERSION` are present.
- [ ] Confirm the SHA-256 file matches the uploaded ZIP.
- [ ] Confirm the in-game title is **Soturine's Chaos Randomizer**.

The ZIP carries its own Mod Manager card, `mod_info/SOTURINECHAOSRANDOMIZER/`: title, description, author, version and picture. It has no resource ID, tag ID, user ID or other field that the BeamNG repository assigns, and the package validator refuses them. Without a tag ID the game does not ask its repository for updates of this mod. When the mod is submitted, the repository adds its own folder with its own ID: remove this one from the submitted ZIP, because the game reads only the first card it finds.

## Media checklist

- [ ] App icon is original and legible as a small selector thumbnail.
- [ ] Main screenshot shows the compact default panel.
- [ ] Advanced screenshot shows filters, seed, Undo, and index state.
- [ ] Gameplay screenshots show both plausible and high-Chaos outcomes.
- [ ] Images contain no copied artwork, brand impersonation, or unlicensed private mod content.
- [ ] Captions accurately label Experimental pre-1.0 limitations.

## Description accuracy checklist

- [ ] Do not promise guaranteed drivability.
- [ ] Do not claim support for BeamNG versions not tested.
- [ ] Do not claim every mod is compatible.
- [ ] State that skin/paint-design selection is not yet implemented.
- [ ] State that safety statuses come from metadata evidence and are not physics/drivability certification.
- [ ] State that seeds require unchanged inputs.
- [ ] State that Vehicle DNA files contain metadata, not required mod assets, and that fingerprints are not cryptographic mod hashes.
- [ ] State that Exact requires a fully verified read-only preflight and field read-back; Compatible may be partial only after confirmation.
- [ ] State that the project is independent and not endorsed by BeamNG GmbH.

## License and attribution

The package contains original project code and an original generated icon under the repository's Apache-2.0 license. Historical randomizers informed behavior research only; their code/assets are not included. Preserve `LICENSE` and `NOTICE` in the submission archive.

## After acceptance

Record the assigned resource ID, approved version, listing URL, exact ZIP SHA-256, supported BeamNG build, and submission date in the changelog/release notes. Keep GitHub and Repository descriptions aligned without claiming later compatibility until it is tested.
