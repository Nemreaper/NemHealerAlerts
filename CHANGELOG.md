# Nem: Healer Alerts — Changelog

---

## v12.1.33 — December 26, 2026

### AddOn List Icon & Tooling Validation

- **Wired miniature hex-only AddOn List icon.** Added `Media/addon-icon.tga` and pointed both Retail and WoW Forever `IconTexture` headers at it while keeping existing logo assets intact.
- **Hardened locale extraction and IconTexture packaging checks.** Fixed the `enUS` locale builder regex (`build_enus_locale.py`) to ignore concatenated diagnostic labels, and added TOC `IconTexture` existence and archive packaging validation checks.

## v12.1.32 — December 25, 2026

### Spec Priority, HUD Preview & Hot-Path Performance

- **Restored monotonic voice-tier vs visual-rank alignment across all 7 healer specs.** Aligned voice urgency tiers with visual alert ranking so higher-priority healer alerts consistently carry matching or higher voice priority.
- **Refined `NemFramework` Live HUD Preview header layout.** Moved the Live HUD Preview alert-name pill into the top header strip and trimmed the redundant `Live HUD · ` prefix from the preview summary when focused.
- **Eliminated combat GC churn on core and diagnostic hot paths.** Pooled allocations in `DeferForModule`, `ResolveDisplayWinner`, `VoiceScheduler`, and `NemDiagnostics` to keep combat frame times clean.

## v12.1.31 — December 25, 2026

### Core Architecture & Aura Tracking

- **Modularized core subsystems into `Core/` modules.** Extracted `AuraAccess`, `CooldownTracker`, `GroupAuraLedger`, `MediaCatalog`, `OptionsPanel`, `ProfileStore`, and `VoiceScheduler` into dedicated `Core/` modules well below Lua 5.1 local-variable limits.
- **Shared group aura ledger and spec reliability improvements.** Consolidated group aura tracking in `Core/GroupAuraLedger.lua`, fixed Restoration Druid Lifebloom timer drift, deepened `NemSpecHelpers`, decoupled diagnostic traces, and gated Holy Paladin glow event listeners.

### Options, Diagnostics & Suite Parity

- **Added Disable in Town and Mute Voice in Solo World controls.** Added town suppression and solo-world voice mute toggles matching the Nem alert suite across all 11 locales.
- **Upgraded shared `/nemdiag` diagnostics to v4 rev 4.** Synced shared `NemDiagnostics.lua` to v4 rev 4 in lockstep across all five Nem addons.

## v12.1.30 — December 24, 2026

### Combat Aura Reliability & Hot-Path Performance

- **Skipped in-combat secret aura churn and reduced cooldown GC.** Suppressed deferred `UNIT_AURA` coalescing while in combat and eliminated hot-path dead-player and cooldown evaluation garbage collection.
- **Co-healer aura ownership filtering.** Filtered player-owned group buffs via `sourceUnit` and `HELPFUL|PLAYER` so buffs cast by co-healers no longer mask your own missing buffs.
- **Out-of-range and offline non-holder skips with holder GUID tracking.** Tracked cast holder GUIDs across Holy Paladin Beacons, Restoration Shaman Earth Shield, and WoW Forever Oath of Light so out-of-range or offline non-holders no longer stall buff scans, and retired holders cleanly when they leave the group.
- **Preserved absent buff states across death and passed through `overrideSpellID`.** Prevented death resets from hiding already-missing buffs until re-applied, and forwarded `overrideSpellID` cleanly through cooldown tracker definitions.

### Healer Spec & WoW Forever Accuracy

- **Holy Paladin Beacon reconciliation.** Reconciled Beacon presence and cast holder state cleanly across combat transitions, roster updates, and group scans.
- **Restoration Shaman Elemental Orbit dual Earth Shield tracking.** Tracked self and ally Earth Shield slots independently when Elemental Orbit is talented so missing either target alerts accurately.
- **Preservation Evoker, Priest, and Restoration Druid fixes.** Preserved proc evaluation on secret player `UNIT_AURA` events with coalesced scheduling for Preservation Evoker, Discipline Priest, and Holy Priest, and prevented duplicate solo Restoration Druid Lifebloom timer rescheduling.
- **WoW Forever coalescing and holder parity.** Brought WoW Forever Paladin and Shaman aura coalescing, ownership filtering, death preservation, and cast holder tracking into parity with Retail.

## v12.1.29 — December 23, 2026

### Combat Frame-Rate & Hot-Path Performance

- **Eliminated HUD animation and cooldown-tracker GC hotspots.** Removed per-frame breathing-group table allocations and cached row visibility checks in `OnUpdateBody`, and reused buffers and static field helpers across `CooldownTracker` and spell/aura lookups to cut combat garbage collection.
- **Coalesced party and raid aura updates for Holy Paladin and Restoration Shaman.** Replaced regex unit matching with O(1) roster unit lookups and debounced burst `UNIT_AURA` events into a single deferred evaluation pass.

### Diagnostics, Addon Metadata & Icon

- **Hardened `NemDiagnostics` log formatting in combat.** Coerced non-string and non-number log arguments cleanly for Lua 5.1 and guarded `canaccessvalue` checks on format strings and `SafeText` output.
- **Updated addon metadata and V4A icon.** Added the `Combat` category and `/nha` options hint to both Retail and WoW Forever addon metadata, and refreshed `Media/logo.tga` to the approved V4A recolored icon.

## v12.1.28 — December 22, 2026

### Combat Frame-Rate & Hot-Path Performance

- **Eliminated per-frame string and closure allocations in HUD updates and combat evaluation.** Guarded `UI.RiseFrame` calls in `OnUpdateBody`, added an IEEE-754 tenth-second timer bucket helper with cached `inlineTimerField` and per-row state keys, eliminated `Evaluate` closure allocations, and reused a 5-slot `CT.cooldownScope` buffer across cooldown events.

## v12.1.27 — December 20, 2026

### Healer Spec Accuracy, Solo Delves & 11-Locale Voice Audio

- **Solo Delve eligibility.** Added Solo Delve detection (`C_PartyInfo.IsDelveInProgress`) so healer alerts activate reliably during solo delves.
- **Preservation Evoker updates.** Added 2-charge Flameshaper and Font of Magic override tracking, `Stasis Release` handling, and dedicated `Temporal Barrier` voice audio across all 11 locales.
- **Restoration Druid and Restoration Shaman updates.** Scoped 12.2 `Dreamsurge` `Swiftmend` tracking and fixed `Nature's Swiftness`, `Efflorescence`, and `Overgrowth`; added Restoration Shaman `Downpour`, `Stormstream`, out-of-combat `Earth Shield` group scanning, and `Water Shield` across Retail and WoW Forever.
- **Priest and Holy Paladin updates.** Added Holy Priest `Benediction`, Discipline Priest `Void Blast` and `Entropic Rift` timer tracking, Holy Paladin `Avenging Wrath` `Judgment` override handling, and WoW Forever `Light's Vigil` deduplication.
- **Complete 11-locale voice audio.** Shipped dedicated ElevenLabs voice cues across all 11 supported locales for all new and updated healer alerts.

### Audio Coordination, Visual Polish & Profiles

- **4-addon voice coordination and pull mute.** Added cross-suite 4-addon voice coordination with a `CRITICAL` fast-path and **Mute Already-Ready Spells on Pull**.
- **HUD, Single Alert Mode, and profile upgrades.** Calibrated HUD palette luminance, added inline cast-ledger timers and `#1..#N` Single Alert Mode rank pills, enabled cross-flavor profile import, and updated to phase-locked `NemFramework` breathing, mover, and preview motion with built-in bounded DEFLATE profile import.

## v12.1.26 — December 19, 2026

### Cooldown & Combat Reliability

- **Strict cooldown readiness and proven-deadline retention.** Cooldown tracking now requires proven readiness, retains proven cooldown deadlines across GCDs and secret API responses, and avoids self-rearming timers.
- **Event-driven gameplay suppression.** Alerts automatically suppress during vehicles, override action bars, pet battles, and out-of-combat mounted or taxi travel without polling.
- **Player-scoped events and zoning refresh.** Spec unit events are scoped to the player where applicable, and zoning into a new instance or continent in the same specialization refreshes cooldown state cleanly.

### Spec & WoW Forever Accuracy

- **Restoration Druid Soul of the Forest and talent checks.** Removed Wild Growth from Soul of the Forest consumers while preserving Rejuvenation, Germination, and Regrowth, and tightened talent checks across healer specs including Holy Priest and Restoration Shaman.
- **Fail-closed group and raid roster scanning.** Out-of-combat aura and group scans (including Lifebloom and WoW Forever Beacon/Oath tracking) now treat unreadable raid or party state as unknown instead of falsely clearing or triggering alerts.
- **WoW Forever Restoration Shaman Riptide timing.** Updated the WoW Forever Riptide cooldown tracking to match the 8-second cooldown.

### Profiles, Diagnostics, Text & Localization

- **Hardened character identity and diagnostics.** Improved regional two-name character profile identity resolution and added secret-value and version-upgrade guards in `NemDiagnostics`.
- **UTF-8 uppercasing, spell name retry, and Audio legend updates.** Added full Latin and Cyrillic UTF-8 uppercasing for alert display text, automatic retry when spell names are not yet cached at login, and updated the Audio tab queue priority legend across all 11 supported locales.

## v12.1.25 — December 14, 2026

### Localization — Complete 10-Language Options Panel

- **Full options panel and alert label translations.** Completed translations across all 10 supported non-English languages (German, Spanish EU/MX, French, Italian, Korean, Portuguese, Russian, Simplified Chinese, and Traditional Chinese) for every `/nha` options tab, alert row control, vertical offset tooltip, voice priority label, HUD typography setting, profile import/export message, Shaman Healing Rain / Surging Totem sound labels, and all healer class spell alert labels (including official Blizzard Russian Evoker class naming).

## v12.1.24 — December 13, 2026

### UI & Visual Polish

- **Updated NemFramework V4 emblem collar and V4A addon icons.** Updated the header emblem collar (`Media/emblem-frame.tga`) to the V4 flat-top 6-bar segmented hex design and refreshed the per-addon emblem mark (`Media/emblem-mark.tga`) and unified Nem Orange V4A addon logo (`Media/logo.tga`).
- **Crisper small-icon rendering.** Enabled trilinear filtering with pixel-snap guards on header emblem, logo, and class/spec gate emblem textures.
- **Preserved full V4A logo colors.** Removed vertex tinting on `Media/logo.tga` fallback slots so full V4A colors remain intact.

## v12.1.23 — December 13, 2026

### Voice Alerts — Priority Order & Timing Fixes

- **Highest-priority voice alerts now play first.** When multiple alerts trigger at the same time in stacked mode (such as entering combat), higher-priority alerts like Spend Essence, Spend Holy Power, and Thunder Focus Tea now play ahead of lower-priority cooldown alerts.
- **Cleaned up voice clip duration table.** Removed a retired Mistweaver voice entry so clip timing metadata matches shipped audio files.

### Combat & Talent Reliability

- **Guarded protected unit values on spell casts.** Preservation Evoker, Mistweaver Monk, and Restoration Shaman now safely ignore protected unit tokens on spell cast events instead of risking a Lua error during combat.
- **Hardened talent node checks.** When a talent node returns an empty or mismatched record, the addon now falls back to checking whether the spell is known instead of treating the talent as unlearned.

### Holy Paladin — Judgment & Holy Prism Fixes

- **Faster hasted Judgment cooldown tracking.** Judgment now re-reads its committed cooldown shortly after cast so haste and cooldown reductions update immediately instead of waiting on the base cooldown estimate.
- **Holy Prism audio rearms cleanly across group transitions.** Leaving and rejoining a group now rearms the Holy Prism voice alert without requiring a cast first.

## v12.1.22 — December 5, 2026

### Patch 12.2 PTR Compatibility

- **Updated interface support for Patch 12.2.** Added interface `120200` alongside current Retail interfaces so the addon loads cleanly on the Patch 12.2 PTR and at launch without out-of-date warnings.

### Restoration Druid — Swiftmend Override Support

- **Tracked transformed Swiftmend casts.** Casting Swiftmend when a talent or proc temporarily replaces it with an override spell (such as Keeper of the Grove's Dreamsurge in Patch 12.2) now resets the Swiftmend cooldown alert and arms the Soul of the Forest alert just like a standard Swiftmend cast.

## v12.1.21 — November 29, 2026

### Restoration Druid — Soul of the Forest & Lifebloom Fixes

The Soul of the Forest alert no longer goes silent after you change talents while solo, and Lifebloom alerts recover correctly after combat.

- **Soul of the Forest survives solo talent changes.** Swapping talents outside a group no longer leaves the alert dead until your next loading screen.
- **Lifebloom re-checks itself out of combat.** When combat ends, the addon confirms where your Lifebloom actually is and corrects its timers to match.
- **Lifebloom alerts only run when you know the spell.** Characters without Lifebloom learned no longer see Lifebloom alerts.

### Performance — Group Events Filtered

Aura changes and spell casts from other group members no longer trigger a full alert re-check for specs that only care about your own buffs and casts, which cuts wasted work in raids and dungeons.

### Voice Alerts — Queue Stall Fixed

Stopping a voice clip early no longer holds up the next voice alert for the full length of the stopped clip.

### Display — Alert Text Font Fixes

- **Non-Latin text on the live alert display.** Alert text in Russian, Korean, and Chinese now falls back to the matching client font instead of showing blank boxes.
- **Font changes apply cleanly.** Changing the alert font no longer leaves some alert text stuck on the previous font.

### WoW Forever — Character Profile Hardening

Characters with regional first-and-last names now resolve their saved profile more reliably, and a character whose name cannot be read no longer creates a stray profile entry.

### Addon Description

The addon list and options panel now describe the addon as healer alerts for procs, cooldowns, and missing buffs.

## v12.1.20 — November 28, 2026

### Options Panel — Language Dropdown Font Fix

Russian, Korean, Simplified Chinese, and Traditional Chinese now show their real names instead of blank boxes in the Language dropdown list and on the closed dropdown button.

- **Multi-script text fallback across options dropdowns.** Non-Latin scripts now fall back cleanly to the matching client font while keeping the options panel font for Latin text.

## v12.1.19 — November 28, 2026

### Options Panel — NemFramework v3.7 Visual Polish & Preview Improvements

The options window has been upgraded to NemFramework v3.7 with refined slate contrast, updated faceted emblem artwork, pure class-colored bay lighting, and smoother editing controls.

- **Click any alert row to preview it.** Selecting an alert in the Alerts tab highlights that row and focuses it in the live HUD preview so you can tune its text, color, and position directly.
- **Snap-to-center HUD dragging.** Dragging the unlocked alert display near the horizontal center of your screen now snaps cleanly to dead center.
- **Cleaner layout and spec headers.** The top-right badge now displays both spec and class (such as Holy Paladin or Holy Priest), Display controls align down a wider uniform column with a dedicated Localization card, and the Voice Queue Priority Reference strips stretch evenly across the Audio tab.

### WoW Forever — Two-Name Character Profiles Fixed

Characters on WoW Forever with regional first-and-last names now keep their own saved profiles instead of sharing a fallback entry or saving with a blank realm.

- **Automatic profile migration.** Characters that already had a profile saved before this update keep their existing profile assignment automatically on next login.

## v12.1.18 — November 27, 2026

### Options Panel — NemFramework v3.5 Machined Lit Slate Redesign

The options window now runs on NemFramework v3.5 Machined Lit Slate, replacing legacy Blizzard widget chrome with a cohesive, four-tier cool-slate surface system and class-colored lighting.

- **Elevated slate surfaces and hardware texture.** Four-tier cool-slate elevation, a 9-slice drop shadow, anodized brushed chrome grain, top-lit chamfered plates, shadowed input wells, and a recessed hex emblem seat framed by a full-width milled seam.
- **Additive class light pipes and subtle lattice detail.** Class-colored additive light pipes highlight active chrome across every healer class, including brushed-platinum white lighting for Priests, paired with a subtle 4% bottom-right hex lattice on sparse tabs.
- **Custom flat glyph kit and cleaner scrolling.** Replaced legacy Blizzard dropdown arrows and close buttons with a flat custom glyph kit, added top and bottom scroll fades, and switched to an auto-hiding scrollbar.
- **Live HUD preview and tab polish.** The HUD preview header now shows a live class-colored dot and reticle, Display controls align cleanly, the Audio tab displays a clean priority legend, and active sidebar tabs remain clearly visible when selected.

## v12.1.17 — November 26, 2026

### Options Panel — Floating Resizable Window and Unified Alerts Tab

The options panel is now a floating, resizable dark-slate window (880x600 by default) that you can drag anywhere on screen and open directly with `/nha`. Blizzard's Settings menu now shows a compact launcher that opens the standalone window.

- **Collapsible live HUD preview.** A preview strip inside the options window shows your active healer alerts and countdown timers as you adjust fonts, colors, sizes, and positions.
- **Unified Alerts tab.** Every alert's visual and audio settings now live together in a compact two-line row with search filtering, compact view, per-alert mute, and reset controls.

## v12.1.16 — November 19, 2026

### Restoration Druid — Lifebloom Warning Timing and Missing Alert

Lifebloom Expiring now warns you about 4.5 seconds before Lifebloom is due to run out, whether you
just applied it or refreshed it. Before, a fresh Lifebloom warned with about 4 seconds left, but a
refreshed one warned with up to 9 seconds left. A refresh keeps part of the old duration, and the
alert did not count it.

- **Cast Lifebloom now means missing.** When Lifebloom is due to have run out and you have not
  recast it, Lifebloom Expiring changes to Cast Lifebloom and plays its voice cue once. Before,
  Cast Lifebloom only showed before your first Lifebloom of a session. If you have Cast Lifebloom
  turned off, Lifebloom Expiring stays up until you recast, as before.
- **Moving Lifebloom to another player.** A Lifebloom cast on a different player counts as a fresh
  15 seconds.
- **Overgrowth.** A Nature's Swiftness Regrowth on a different player no longer makes the next
  Lifebloom warning late.

The game does not let addons read buffs during combat, so these alerts follow your own casts. They
cannot tell when Lifebloom is dispelled or when its target dies, and after a Tranquility with
Flourish the warning still comes early. `/nha lb` shows what the alert currently expects. This
change has not been tested in game on a Druid yet.

## v12.1.15 — November 18, 2026

### All Specs — Checked Against the Patch 12.1.7 Test Build

The addon was checked against the 12.1.7 test build. Every game function and event the retail alerts rely on is unchanged from 12.1.5, and the 12.1.7 test notes list no healer spell changes so far. No alert behaves differently in this version. The alerts have still not been tested in game on 12.1.7, because the patch is not live.

## v12.1.14 — November 15, 2026

### All Specs — Ready for Patch 12.1.7

The addon is now marked compatible with WoW patch 12.1.7, so it will not show as out of date when the patch arrives. The alerts have not been tested on 12.1.7 yet, because the patch is not live. Nothing changes on 12.1.5.

## v12.1.13 — November 11, 2026

### WoW Forever — Paladin Voice Cues

Oath of Light and Light's Vigil now speak. Both Paladin alerts used a generic ping. They now have their own voice cue in every supported language, like the other Forever alerts. The new cues appear only on WoW Forever. Retail's sound list is unchanged.

## v12.1.12 — November 10, 2026

### New: WoW Forever Support

The addon now runs on the WoW Forever client as well as on retail, from the same download.

Healer alerts turn on only when most of your talent points are in a healing tree: Restoration
Druid, Holy Paladin, Discipline or Holy Priest, or Restoration Shaman. A Balance Druid, Shadow
Priest, Retribution Paladin or Enhancement Shaman gets no healer alerts, even with some points in a
healing tree. Each alert also needs its own talent, so if you have not taken Wild Growth, its alert
stays off. Learning or unlearning a talent, or switching your main tree, updates the alerts
straight away with no reload needed.

| Class | Alerts |
|---|---|
| Druid | Swiftmend, Wild Growth |
| Paladin | Holy Shock, Light's Vigil mark cue, Oath of Light reminder |
| Priest | Prayer of Mending, Penance |
| Shaman | Riptide |

- **Every rank works.** Each alert follows the highest rank you have learned.
- **Light's Vigil cue.** After you cast Light's Vigil, a "Holy Shock the marked target" cue shows
  while Holy Shock is ready. It clears when you cast Holy Shock or when the mark runs out.
- **Oath of Light reminder.** Shows when no one in your group has your Oath of Light.
- **Matches retail.** Alert order, colours and voice cues match the retail versions of the same
  spells. Light's Vigil and Oath of Light use the Ping sound until they get voice lines.
- **Your language.** On a non-English client, the Wild Growth, Prayer of Mending, Penance and
  Riptide voice cues in the sound menu show in your game's language.
- **Tested by the community.** If an alert misbehaves on WoW Forever, type `/nha debug` and paste
  the output into your bug report. It shows whether the addon sees you as a healer and why, plus
  each alert's talent state, or your points in each talent tree when healer alerts are off.

Nothing changes on retail: the same files load and every alert behaves as before.

### Holy Priest — Ultimate Serenity Detection Fixed for 12.1.5

Patch 12.1.5 swapped the talent positions of Ultimate Serenity and Holy Celerity. The addon was still
reading the old position, so the Holy Word: Sanctify reminder stayed hidden if you took Holy
Celerity, and appeared even though Sanctify had been replaced if you took Ultimate Serenity. Both
cases now behave correctly.

## v12.1.11 — October 13, 2026

### Patch 12.1.5 Compatibility

Updated for World of Warcraft 12.1.5. The addon is no longer flagged as out-of-date and is enabled by default again after the patch — no feature changes in this release.

## v12.1.10 — September 14, 2026

### All Specs — Alerts Stay Visible Through Unrelated Abilities

Ready cooldown reminders no longer disappear when another ability triggers the global cooldown.
This includes Wild Growth, Healing Rain, and Unleash Life. Healing Rain stays visible while it is
being cast and clears when the cast succeeds.

Cooldown and charge reminders now retain their last valid result through unrelated updates and
recover correctly when a cooldown ends, charges change, or a spell is replaced. When the game
withholds information needed to prove readiness, the affected reminder waits for fresh information.

### Single Alert Mode — Stable Alert Order

A reminder whose status briefly becomes unavailable keeps its place for up to two seconds while
its text is hidden. The next eligible reminder takes over when that wait ends or the previous
reminder is resolved. Switching display modes no longer repeats an announcement already heard.

### Restoration Druid — Earlier Lifebloom Reminder

Lifebloom Expiring returns 10.5 seconds after each successful Lifebloom cast and stays until the
next cast. Cast Lifebloom remains the initial reminder before the first cast. Existing settings
are preserved, and the reminder keeps its timing through combat and group changes.

### All Specs — More Reliable Announcements and Recovery

Normal gameplay announcements are spaced at least two seconds apart, with at least four seconds
between starts of the same reminder. Bundled clips retain enough time to finish, and an
announcement that could not start can retry while its reminder is still relevant.

Death, disabling the addon, changing specialization, and leaving a test preview cancel stale
announcements. Alerts remain hidden while dead and recover without replaying reminders already
announced. Holy paladin and Preservation evoker resource reminders also update when the maximum
resource changes.

### Voice Cues — Shorter Localized Recordings

Shortened nine Italian, Russian, and Traditional Chinese recordings so their warnings fit more
comfortably between other announcements. Their playback timing now follows the replacement clips.

## v12.1.9 — September 13, 2026

### All Specs — Gotham Font Loading

Fixed Gotham Narrow Ultra being replaced by Roboto on the first healer alert, including after
switching from tank to healer when entering a dungeon.

## v12.1.8 — September 12, 2026

### All Specs — Test Preview and Font Fixes

Single Alert Mode now shows one enabled alert in the test preview. Toggling the option updates
the preview immediately, and turning it off restores each alert's saved position.

Selected fonts now recover after a temporary loading failure. Starting the test preview also
refreshes alert text, so an earlier fallback font does not remain stuck on screen.

## v12.1.7 — September 8, 2026

### All Specs — Separate Collapsed Alert Position

Single Alert Mode now places healer alerts at Y=25 relative to the alert frame, with the existing
font-size scaling. Expanded alert positions remain unchanged. Entropic Rift no longer displays a
countdown, so all healer alerts show text only.

### All Specs — Damaged Settings Recover Selectively

Malformed saved settings and imported profiles no longer break the addon at login. Valid profiles
and fields are retained, invalid values return to safe defaults, and unknown future settings are
preserved instead of being discarded.

### All Specs — Hidden Combat Data No Longer Becomes a False Alert

Power, cooldown, charge, talent, and specialization reads now wait when World of Warcraft marks the
result inaccessible. Alerts recover when the value becomes readable again, and temporary spell
replacements return to the correct cooldown identity when their source ends.

Charge refunds and changes to the maximum number of charges are reflected when readable data
arrives. An estimated cooldown ending no longer makes an alert claim a spell is ready.

Switching specializations immediately hides the previous spec's alerts and cancels its pending
checks, so old reminders cannot return after the switch.

### All Specs — Safer Test, Movement, and Font Controls

Entering combat cancels the visual Test preview immediately. Live alert text remains mouse-inert,
while a dedicated mover overlay handles repositioning. The font picker now keeps saved choices
visible, prefers the bundled copy of a font, and caches one bounded set of controls
for each specialization visited during the session.

Restoring defaults now refreshes saved text, colors, sounds, and position controls immediately.
Combat Only and Enable Voice Alerts are available in General and Audio settings. Turning voice
alerts off leaves generic sounds and sound previews available. Missing regional translations for
frame unlocking, Single Alert Mode, and the combat restriction on Test mode have been restored.

### Fonts — Restored Catalog and Saved Choices

All 32 restored historical font selections are available again, bringing the bundled catalog to
45 distinct fonts. The picker also includes fonts registered by other addons. Existing selections
are preserved, with locale fallbacks for characters a chosen font cannot display.

Alert text defaults to Gotham Narrow Ultra and addon menus use Prototype. The original Gotham
font is restored, including its Cyrillic characters. Profiles affected by the earlier unwanted
switch to Roboto receive a one-time repair, and later deliberate font selections are respected.
Gotham no longer silently falls back to Roboto when the font has loaded successfully.

### Voice Cues — Timing Follows the Selected Language

Voice overlap protection now uses the recorded duration of the selected language's cue instead of
assuming the English length. This keeps translated lines from being cut off or blocking the next
warning longer than necessary.

### Holy Priest — Obsolete Diagnostic Watcher Removed

The old Sanctuary diagnostic watcher has been removed. Stale aura and roster re-checks that
belonged to an older design are gone as well.

### Preservation Evoker — Talent Refresh Stops After a Spec Switch

A talent refresh that was already queued no longer runs after you leave Preservation.

### Restoration Druid — Disabled Abundance Stays Off

While Abundance is disabled for Patch 12.1, the addon no longer watches Rejuvenation auras or
talent state for it.

### Restoration Druid — One Lifebloom Reminder

The two Lifebloom alerts are replaced by one Cast Lifebloom reminder. Each successful Lifebloom
cast starts a 15-second interval. After that interval, the reminder stays visible until the next
cast. The interval survives combat and group changes, and existing Cast Lifebloom settings are
preserved. This is a reminder based on your casts, not a check that Lifebloom is missing.

The Tree of Life/Reforestation alert has been removed.

## v12.1.6 — August 29, 2026

### Holy Paladin — Holy Prism Speaks Once Per Cast

The Holy Prism cue now says its line once when the alert appears, then stays quiet until you actually cast Prism. Before, anything that made the addon re-check the alert could set the cue off again while the same alert was still on screen — spending or gaining Holy Power was enough to do it, and so was a moment where your Holy Power could not be read at all.

The alert itself is unchanged. It appears on the same conditions and clears the same way, in both stacked and Single Alert Mode.

## v12.1.5 — August 21, 2026

### Raid Frame Glow Removed

The raid frame glow is gone from every spec, and so is the support for EnhanceQoL, Danders, and Ellesmere raid frames that existed to carry it.

The glow needed to read other players' buffs to know which frame to light up. World of Warcraft 12.1 closed that off in combat, which is exactly when the glow mattered, so it could not be made reliable. The alerts themselves are unaffected — they never depended on it.

Nothing to change in your settings. The "Glow Raid Frames" option is removed and its saved value is cleared for you.

### Single Alert Mode Holds an Alert Until You Resolve It

An alert on screen now keeps its place until it actually resolves. Nothing takes the slot away from it, no matter how the priority order ranks the two. When the alert on screen clears, the highest-priority alert still waiting moves in.

Priority decides who goes next, not who can interrupt what you are already reacting to.

### Single Alert Mode Speaks Every Alert

With one alert on screen at a time, each alert says its cue the moment it appears. Before, an alert that took the slot while another cue was still finishing stayed silent, so roughly every other alert arrived without a voice line.

The old timing rules are still in force when alerts are stacked, where all of them can fire at once and something has to stop seven cues overlapping. Nothing about stacked mode changed.

### Single Alert Mode Clears Correctly When You Die or Turn an Alert Off

Two cases left the last alert frozen on screen. Dying cleared everything the spec was tracking but the alert stayed drawn, and unchecking the alert currently on screen did not remove it. Both are fixed, and unchecking the alert on screen now hands the slot straight to the next one waiting instead of going blank.

Stacked mode never had either problem and is unchanged.

### Discipline Priest

- Power Word: Shield's voice cue is now high priority (was low), and Entropic Rift's is now low priority (was high). Both alerts are unchanged on screen; this only affects which cue wins when two want to speak at once.

### Under the Hood

- The shared cast ledger is gone. Restoration Druid was the only spec that still needed cast evidence, so Lifebloom now keeps its own timing inside the Druid module.
- Restoration Druid's Lifebloom alerts are unchanged in behaviour: the expiring cue still fires inside the pandemic window, and the missing cue still holds its tongue when it cannot prove Lifebloom is actually gone.

## v12.1.4 — August 17, 2026

### Nine New Languages

Nem: Healer Alerts now speaks German, Spanish (Spain), Spanish (Latin America), French, Italian, Korean, Portuguese (Brazil), Russian, and Simplified Chinese — alongside the English and Traditional Chinese it already supported.

This is not just translated menus. Every alert has a **spoken voice cue** in each of those languages, so the addon talks to you in the language you play in. The addon follows your game client automatically; there is nothing to select.

### Alert Names Come From Your Own Game Client

Spell names shown on alerts and in the options panel are now read from your game client rather than written into the addon. Every spell name is the one Blizzard uses in your language, spelled exactly the way it appears on your action bar — and it stays correct if Blizzard renames a spell.

The voice cues follow the same rule wherever possible: when a cue names a spell, it speaks the client's own name for it, so no Blizzard term is hand-translated.

### Restoration Shaman — Healing Rain and Surging Totem

Two new ready alerts. Healing Rain speaks up when it comes off cooldown, and Surging Totem does the same for players who take it — correctly following its own 25-second cooldown rather than the shorter one it replaces. Only one of the two ever shows, matching whichever spell you actually have.

### Holy Paladin — Holy Armaments Alert Restored

The Holy Armaments alert works again. It had been watching the wrong spell and so never fired.

### German and Portuguese Corrected by Native Reviewers

Native speakers reviewed both languages, and the wording is now Blizzard's own:

- **German** — Atonement is *Abbitte* (the previous *Sühne* is Blizzard's word for Penance), Holy Armaments is *Heilige Bewaffnung*, Serenity is *Epiphanie*, Sanctify is *Heiligung*, and Germination is *Verschmelzung*. Option labels were tidied throughout.
- **Portuguese (Brazil)** — Lifebloom is *Brotar da Vida*, Swiftmend is *Recomposição Rápida*, and Riptide is *Contracorrente*. "On/off" and "enabled/disabled" had shared a single word, which made the status line ambiguous; they are now distinct.

The affected voice cues were re-recorded so what you hear matches what you read.

### Traditional Chinese Voice Lines Rebuilt

The Traditional Chinese cues are now a complete set spoken by a single voice, instead of a mix. Holy Word cues keep their longer spoken form in Chinese, where the short form is a single character and too abrupt to hear clearly.

### Sound Picker and Options Polish

- The generic sounds (Bell, Beep, Drums, Heartbeat, and the rest) are now named in every language rather than sitting in English inside a translated menu.
- **New:** `/nha resettext` clears custom alert text across every profile at once.
- All eleven languages now carry an identical set of options, so no language is missing a setting the others have.

### Restoration Druid — Lifebloom Refresh Warning

The Lifebloom refresh warning could stop working part-way through a fight when the game briefly made your own Lifebloom unreadable. The countdown now holds through those moments instead of breaking, so the warning still reaches you in time to refresh.

### Restoration Druid — Lifebloom Glow in Combat

The Lifebloom frame glow and the expiring warning stopped working once a fight started. WoW 12.1 hides every buff reading in combat, so the addon could no longer see your own Lifebloom on a raid frame. Both now follow the Lifebloom casts you make instead, so the glow lights the right player and the warning still reaches you mid-fight.

The alert stack is tidier too. Abundance is gone on 12.1 and no longer holds an empty row, Soul of the Forest sits under Tree beside Swiftmend and Reforestation, and Lifebloom moved up a slot — so the test display has no gaps in it.

### Preservation Evoker — Reversion, Merithra's Blessing, and Frame Glows

- **The Reversion frame glow works in combat again.** It follows your own Reversion casts rather than a buff reading the game now hides once a fight begins, and it lights the target of Merithra's Blessing as well as a direct Reversion. It also goes dark properly instead of freezing on whoever was lit when the pull started.
- **The Echo glow is retired.** Nothing in the game reports when an Echo is used up, so a glow there could point at a player who no longer has it. It stays dark rather than lying to you.
- **Reversion waits for both charges.** The alert no longer fires on a single charge while Merithra's Blessing is up.
- **Merithra's Blessing has its own alert**, with its own colour and a voice cue in every language. It takes over the Reversion line while the proc is up and hands it straight back when it ends.
- **The alert stack was reordered and recoloured** — Dream Breath, Fire Breath, Temporal Anomaly, Verdant Embrace, Merithra's Blessing / Reversion, Essence. Essence is now red and the Reversion line simply reads "REVERSION". Colours you picked yourself are kept.

### Holy Paladin — Beacons and Holy Shock

- **Beacon of Light and Beacon of Faith work in combat again.** WoW 12.1 hides every buff reading once a fight starts, so the addon now reads your beacons at the last possible moment before that happens and keeps the reading current from your own casts.
- **Beacon of Virtue follows its cooldown only.** It goes quiet the moment you cast it and returns the moment it is ready.
- **Holy Shock is no longer late.** It reads the game's own recharge clock instead of estimating it, so a proc that hands back a charge is picked up straight away. With Light's Conviction the alert fires the instant both charges are back; without the talent it keeps its proven single-charge timing.

### Discipline Priest — Power Word: Shield Glow

- **Power Word: Shield lights up the ally you cast it on**, and keeps lighting them through the fight. WoW 12.1 stopped letting addons read buffs on your group in combat, so the glow now follows the cast itself.
- **A shield upgraded to Void Shield glows purple** instead of white. The colour is settled at the moment you cast, so a proc that fires straight afterwards no longer repaints a shield you already placed.
- **The glow lasts as long as the shield really does.** The addon reads the true shield duration whenever you are out of combat and uses it from then on, instead of falling back to a short safe guess.
- **Several shields glow at once**, one per ally you cast on. Allies healed by a smart or area effect are deliberately left dark: nothing in the game tells the addon who they were, and a guessed glow is worse than no glow.
- **Removed the Spread Atonement alert**, its party and raid threshold options, and its raid frame glow. The count it was built on cannot be read at all in combat on 12.1, so the alert had gone permanently silent and could not be rebuilt without guessing.

### Holy Priest — Renew and Prayer of Mending Glows Removed

- **Removed the Renew and Prayer of Mending raid frame glows.** On 12.1 the game stopped letting addons read buffs on your group in combat, so both glows froze on whatever they happened to be showing when the pull started and stayed wrong until it ended.
- **Neither glow could be rebuilt from your casts.** You never cast Renew at anyone — Holy Word: Serenity and Holy Word: Sanctify apply it for you. Prayer of Mending moves to a new ally every time its holder is hit, and nothing tells the addon where it went. A glow on the wrong ally is worse than no glow, so both are gone rather than guessed.
- **The Prayer of Mending, Holy Word: Serenity and Holy Word: Sanctify cooldown alerts are unchanged.** They read spell cooldowns and charges, never buffs on your group, so the blackout never touched them.
- Dropped a hidden Prayer of Mending counter that rescanned your whole group every time any buff changed and fed nothing but a debug line.

### Mistweaver Monk — Glows Removed, Kick Alert Added

- **Removed the Enveloping Mist and Renewing Mist raid frame glows**, for the same reason: in combat on 12.1 they could no longer see the buffs they were drawing, so they held a stale picture for the whole fight. An unreadable Enveloping Mist also blocked the Renewing Mist glow from updating at all.
- **Neither could be rebuilt from your casts either.** Renewing Mist travels to another ally on its own and nothing names the ally it moves to, and Enveloping Mist has no duration the addon can prove on 12.1, so a glow could easily outlast the buff.
- **The Thunder Focus Tea and Renewing Mist charge alerts are unchanged.** Both read spell charges rather than buffs on your group.
- **Removed the missing Enveloping Mist alert.** It asked whether one particular ally still had the buff, which is exactly the question combat refuses to answer on 12.1, so it had gone quiet whenever it mattered most.
- **Added a kick cooldown alert in its place.** It shows Rushing Wind Kick when you have the talent and Rising Sun Kick when you do not, never both, and it uses the same line on the display either way. Each has its own spoken cue in every supported language.
- **Fixed the kick alert going dark after your first cast of a fight.** It had no cooldown length of its own and asked the game for one through a call 12.1 no longer has, so the first cast left it unable to time anything and the alert stayed hidden until you dropped combat. It now carries its own length, and still prefers the real cooldown whenever the game will report one.

### Options Panel — Room for Long Translations

The buttons along the bottom of the options panel now grow to fit their own labels and lay themselves out around the version number, so a longer translation reads in full instead of running past its button. Locales whose script the bundled fonts do not cover keep the game's own font for the panel title, so nothing is left blank.

### All Specs — Alert Reliability

- **Restricted aura reads now fail safely.** When WoW 12.1 hides aura data—or cannot prove that a visible buff belongs to you—the addon holds the previous state instead of guessing. This prevents false missing alerts and stale glow changes when another healer's copy is returned first.
- **Restricted fights no longer reuse stale buff counts or timers.** At the restriction boundary, Lifebloom, Abundance, Reforestation, Soul of the Forest, Atonement, and Soothing/Enveloping alerts stay quiet unless the addon still has trustworthy evidence. They reconcile automatically when the restriction lifts, while alerts backed by your own casts continue normally.
- **Ready alerts recover consistently.** Cooldown and charge alerts now begin in the correct state at the pull, survive battle resurrection, and resume cleanly after the game temporarily hides combat information.
- **Charge alerts wait for the real cap.** Multi-charge spells alert only when every charge is available, while ordinary cooldown spells no longer get mistaken for charge-based abilities.
- **Spec-specific gaps are closed.** Mistweaver cooldown updates, Discipline's Entropic Rift state, and Restoration Shaman's Stormstream state now recover correctly after death and other state changes.
- **Safer options and profiles.** Restore Defaults includes the addon toggle and sound channel, test mode stops when switching to an unsupported spec, and malformed profile imports no longer break every login.
- **Cooldown alerts no longer vanish at the pull.** A brief unreadable moment just before combat could be mistaken for the spell being on cooldown, which hid the alert for a full cooldown. It no longer is.

### Diagnostics — Clearer Troubleshooting Tool

The troubleshooting window that collects a log for bug reports was called "Nem Recorder", which sounded like it captured audio or video. It is now **Nem Diagnostics**, and the window, its messages, and its commands all say so.

- `/nemdiag` is the command. `/nem` still works as a short alias, so nothing you already type stops working.
- `/nemdiag start`, `/nemdiag stop`, and `/nemdiag toggle` control a session. `toggle` replaces the old `rec`.
- "auto-record on combat" is now "auto-start on combat", and an empty window reads "no diagnostics collected yet".

Saved sessions now live under the new name, so one previously saved session will not carry across this update. Start a fresh one and everything behaves as before.

Short commands were added so a report can be captured mid-fight without typing the long form: `/nems`, `/neme`, `/nemm`, `/nemc`, `/nemd`, and `/nemo`. Holy Paladin also gained `/nha hstrace`, which records what the game reports about Holy Shock around each cast so a timing problem can be reported without guesswork.

---

## v12.1.3 — August 8, 2026

### Preservation Evoker — Alerts Fixed and Expanded

**Preservation Evoker alerts were completely dead in v12.1.2.** Nothing appeared and nothing played, for every Preservation alert including the Reversion and Echo frame glows. They work again.

Dream Breath is also fixed: its ready cue was watching the heal-over-time it leaves behind instead of the cast itself, so it could stay quiet when the spell was actually available.

Preservation now gets a full alert set to match the other healers:

- **Essence Capped** — fires when Essence is sitting full and regeneration is going to waste, the way the Holy Power cue works for Holy Paladin.
- **Reversion** — replaces the old "Reversion Low" spread reminder. It now watches your charges and speaks up when both are sitting full and recharge time is being thrown away.
- **Verdant Embrace Ready** — aware of the second charge from Wings of Liberty.
- **Temporal Anomaly Ready** — correctly follows Temporal Barrier for players who take it, since that talent replaces Temporal Anomaly rather than sitting alongside it.
- **Fire Breath Ready** — aware of the second charge from Flameshaper's Legacy of the Lifebinder.

Ready cues for Temporal Anomaly, Verdant Embrace, Dream Breath and Fire Breath now hold up during the moments when the game hides cooldown information in combat, using the same approach already proven on Holy Paladin.

The Reversion and Echo frame glows no longer have their own entries in the alert list. They now switch on with the single Cuff Glow setting like every other spec, and the Reversion glow takes its color from the Reversion alert.

### Restoration Shaman — Riptide Cuff Glow

Raid and party frames now glow while your Riptide is active on that unit, so you can see coverage at a glance without watching cooldown timers. The glow clears as soon as Riptide falls off.

### Restoration Shaman — Traditional Chinese Voice Lines

Ancestral Swiftness, Healing Stream Totem (and its Stormstream Totem upgrade), Nature's Swiftness, Riptide, and Unleash Life now have Traditional Chinese voice lines, completing full Chinese voice coverage for Restoration Shaman.

### Mistweaver Monk — Renewing Mist Simplified

Renewing Mist is now a single alert instead of two overlapping ones. It fires when both charges are available, using the same reliable charge-cap detection that already drove the sound and party-frame glow. The separate low-coverage reminder and its two target-count sliders are gone — there's nothing left to configure.

### Enhance QoL Compatibility

Frame glows — including the new Riptide cuff glow — now work on Enhance QoL's party and raid frames, not just the default Blizzard frames. This activates automatically if you use Enhance QoL; there's nothing to configure.

### Ellesmere UI Compatibility

Frame glows now work on Ellesmere UI's party and raid frames, for every healer spec. This activates automatically if you use Ellesmere UI, and there's nothing to configure. Because Ellesmere's frames are protected by the game, the glow is drawn on a separate frame that follows each unit frame instead of attaching to it, so click-casting and every other Ellesmere interaction are unaffected. Glows keep up with layout, sort, and group changes, and a frame that appears mid-fight — a battle res, or someone joining — picks up its glow right away instead of waiting for combat to end. Nothing loads or runs for players who don't use Ellesmere UI.

### Alert Label Cleanup

Dropped the redundant "Ready" suffix from cooldown alert labels — Power Word: Shield, Penance, PW: Radiance, and Mind Blast for Discipline; Prayer of Mending, Holy Word: Serenity, and Holy Word: Sanctify for Holy; Riptide, Stormstream Totem, Unleash Life, Nature's Swiftness, and Ancestral Swiftness for Restoration Shaman; Thunder Focus Tea for Mistweaver. The alert firing means "ready" — the label doesn't need to say it too.

## v12.1.2 — August 8, 2026

### All Healer Specs — More Reliable Ready Alerts

- **Charge alerts recover cleanly.** Readiness cues now re-arm correctly after casting multi-charge spells, survive a reload or talent swap, and keep working when the game temporarily hides combat values.
- **Group and profile handling is steadier.** Raid-frame alerts keep their place as group unit tokens change, your custom alert colors survive a defaults reset, and profile names behave consistently in the options panel.

### Mistweaver Monk — Renewing Mist Capped

- **New capped-charge alert.** Renewing Mist now gives its own visual and sound cue when both charges are available, clears immediately after a cast, and returns reliably when the second charge refreshes.

### Holy Paladin — Judgment and Alert Layout

- **Judgment Ready.** Judgment now has a dedicated ready alert that follows its real cooldown reductions.
- **Clearer alert order.** Holy Prism, Divine Toll, and Holy Armaments share the top ready slot; Holy Shock, Judgment, and Spend Holy Power now follow in priority order, with Spend Holy Power at the bottom.

### Restoration Druid and Shaman — Reliable Spell Reads

- **Restoration Druid.** Reforestation and Swiftmend now stay aligned with their live aura and charge state.
- **Restoration Shaman.** Healing Stream Totem correctly changes to Stormstream Totem when talented, including the matching sound, and ready alerts remain responsive during busy pulls.

### Priests — Charge Recovery

- **Holy and Discipline.** Prayer of Mending, Serenity, Sanctify, Penance, Radiance, and Mind Blast resynchronize their readiness after reloads and combat transitions instead of waiting for an unrelated game update.

## v12.1.1 — August 4, 2026

### Restoration Shaman — Rebuilt Alert Set

Restoration Shaman's alerts have been reworked around live cooldown and charge tracking instead of guesswork, and Traditional Chinese now fully covers every alert name and on-screen text.

- **Riptide Ready** replaces the old Riptide coverage-threshold alert. It now fires the moment Riptide hits its third charge, the same reliable charge-cap tracking used by cooldown alerts elsewhere in the addon.
- **Healing Stream Totem** now fires reliably right at its real recharge time.
- **New: Stormstream Totem Ready.** When your Apex Talent upgrades your next Healing Stream Totem into Stormstream Totem, a dedicated alert takes over that same slot with its own color and sound.
- **Nature's Swiftness and Ancestral Swiftness are now separate alerts**, each with its own sound, so Farseer and Totemic players each see and hear the correct one.
- **Surging Totem alert removed.** It wasn't reliable enough to keep.
- **Earth Shield Missing alert removed.** It wasn't actionable enough to keep.

### Restoration Shaman — New Sounds and Colors

- **Dedicated sounds** added for Riptide, Healing Stream Totem, Stormstream Totem, Nature's Swiftness, and Ancestral Swiftness.
- **Every alert now has its own distinct, high-contrast color** so they're easy to tell apart at a glance.
- Alert positions were tightened up now that Surging Totem is gone.

---

## v12.1.0 — July 30, 2026

### All Specs — World of Warcraft 12.1 Support

- **Updated for patch 12.1.** The addon no longer shows as out of date on 12.1, and still loads on 12.0.
- **Fixed a constant stream of errors while healing on 12.1.** Patch 12.1 changed how the game reports buff and debuff changes on your group, and the addon could no longer read those reports — every time a heal landed it threw an error, hundreds of them per fight, on every healing spec. Every alert that watches buffs on your group — Atonement, Renewing Mist, Riptide, Rejuvenation, Lifebloom, Prayer of Mending, and Soul of the Forest — now recognises when an update can't be read and re-checks your group directly instead. Alerts stay accurate, and the errors are gone.
- **Fixed errors and stalls during loading screens.** On zoning in, the addon searched every single frame in your interface — including everything created by your other addons — to find your raid frames. With a heavy UI that search could run long enough for the game to cut it off with a "script ran too long" error. It now looks only where raid, party, and arena frames actually live, and waits for the loading screen to finish first.

---

## v12.0.30 — July 19, 2026

### Traditional Chinese — Holy Paladin Alert Coverage

- **Holy Prism, Divine Toll, and Holy Armaments now speak Traditional Chinese.** The three alerts added in v12.0.29 shipped with English voice cues only; they now have localized voice clips and translated names — 神聖稜石, 神聖鳴響, and 神聖武裝 — throughout the alert text, the Visual and Audio option lists, and the sound dropdown, matching the rest of the Holy Paladin alerts.

---

## v12.0.29 — July 18, 2026

### Holy Paladin — Re-enabled and Expanded

- **Holy Paladin support is active again** with eight talent-aware alerts: missing Beacon of Light, Beacon of Faith, or Beacon of Virtue; capped Holy Shock; capped Holy Power; Holy Prism ready; Divine Toll ready; and capped Holy Armaments.
- **Missing Beacon alerts are now reliable in real groups.** The addon finds the player's own Beacon even when another Paladin's copy is returned first, correctly reports a Beacon as missing instead of staying silent when a group member's aura data can't be read directly, and refreshes raid-frame glows after talent changes.
- **Holy Shock and Holy Armaments now follow their real charge caps.** Two-charge Holy Shock is guarded against the brief stale 2/2 snapshot immediately after a cast, while haste changes, hidden combat values, and genuine refunded charges resynchronize without leaving the alert stuck.
- **Cooldown alerts follow the selected build.** Holy Prism and Divine Toll use committed cooldown updates for Quickened Invocation and other reductions. Lightsmith replaces Divine Toll with Holy Armaments, so only the valid alert can appear, and the two abilities share one screen position.
- **Holy Power overcap protection is built in.** Holy Prism and Divine Toll stay quiet above 2 Holy Power and never reuse a stale resource value when the live read is unavailable.
- **New sounds and visual defaults.** Holy Prism, Divine Toll, and Holy Armaments now have their own alert sounds alongside the existing Beacon and Holy Shock cues, and every alert has a distinct high-contrast color. `/nha debug` now reports every alert's live state for troubleshooting.
- **Cleaner alert names.** "Holy Shock Charges Capped" and "Holy Armaments Capped" are now just "Holy Shock" and "Holy Armaments" in the Audio and Visual option lists, matching the naming style of every other alert.

### Restoration Druid — Alert Reliability Fixes

- **Swiftmend Ready now fires at the true charge cap.** The alert waits for both charges when Prosperity is selected and one charge otherwise, and its recharge tracking now recovers correctly after reloads and zone changes.
- **Soul of the Forest follows your selected talents.** Its alert and raid-frame glows stay dormant without the talent, clear immediately when the talent is removed, and Wild Growth now correctly consumes the proc alongside Rejuvenation, Germination, and Regrowth.
- **Ready sounds no longer replay every pull.** Wild Growth and Swiftmend cues fire for genuine ready transitions instead of repeating whenever combat starts, while still announcing abilities that are ready on the first pull.

### Discipline Priest — Charge Alert Reliability Fix

- **Penance, Power Word: Radiance, and Mind Blast recharge timing now resyncs correctly** on login, reload, and combat start/end. A field-name mismatch was silently preventing the addon from re-arming its recharge timer against the live cooldown API at those moments, so a charge earned back while away could go unnoticed until the next unrelated update.

### Holy Priest — Charge Alert Reliability Fix

- **Prayer of Mending and both Holy Words (Serenity, Sanctify) recharge timing now resyncs correctly** on login, reload, and combat start/end. The same field-name mismatch as Discipline Priest's fix above was silently preventing the addon from re-arming its recharge timer against the live cooldown API at those moments, so a charge earned back while away could go unnoticed until the next unrelated update.

### Mistweaver Monk — Alert Reliability Fixes

- **Thunder Focus Tea stays accurate through reloads and hero-tree swaps.** Its alert now uses the correct 24-second recovery for Conduit of the Celestials, adjusts cleanly when Endless Draught changes the charge cap, and stays quiet when hidden or stale charge data cannot prove the spell is ready.
- **Renewing Mist and Enveloping Mist tracking is safer in combat.** Restricted aura, channel, cast, and unit data can no longer break alert evaluation or leave Soothing Mist channel state stuck, while confirmed missing auras now clear without unnecessary fallback scans.
- **Mistweaver activation and options coloring are corrected.** The module now registers under the proper Monk specialization slot, and its options use the current Monk class color with a safe fallback when that color is unavailable.

## v12.0.28 — June 20, 2026

### Mistweaver Monk — Traditional Chinese Voice Fix

The Spread Renewing Mist alert was speaking its English voice cue even with the game set to Traditional Chinese. It now plays the Chinese Renewing Mist recording, matching the rest of the interface.

### Restore Defaults — Safer and More Complete

- **Confirmation prompt.** Clicking Restore Defaults now asks you to confirm before resetting, so an accidental click can no longer wipe your settings.
- **Font Outline now resets too.** Restoring defaults previously left the Font Outline setting untouched — it now returns to Outline along with everything else.
- **`/nha reset` now matches the button.** The slash command used to wipe every saved setting and force a UI reload; it now runs the exact same in-place restore as the Restore Defaults button — same confirmation prompt, no reload.
- **Reset is now complete.** Restoring defaults (from either the button or `/nha reset`) also returns per-alert enable/sound toggles, sound choices, alert thresholds, flash animation, and CompactUnitFrame glow to their defaults — settings the button previously skipped. Your enabled state, audio channel, and language are intentionally left alone.

## v12.0.27 — June 16, 2026

### Patch 12.0.7 Compatibility

Updated for World of Warcraft 12.0.7. The addon is no longer flagged as out-of-date and is enabled by default again after the patch — no feature changes in this release.

## v12.0.26 — June 14, 2026

### New: Traditional Chinese (繁體中文) Support

Nem: Healer Alerts is now fully available in Traditional Chinese. Selecting 繁體中文 from the language dropdown translates the entire interface: all 120 on-screen strings, the options panel, the sound picker (class voice-cue names plus the Class TTS and Generic headers), and the per-spec alert threshold labels (Target Atonement, Riptides, Renewing Mist, Abundance Threshold).

**Traditional Chinese voice pack.** A complete set of 33 spoken cues covers every alert that fires across all seven healer specs, so the voice callouts are in Chinese to match the rest of the interface. The voice audio also moves to the suite-standard .ogg format.

**CJK text now renders on any client.** Chinese characters previously showed up as empty boxes when playing on a non-Asian game client. The options panel and on-screen alerts now use the client's built-in CJK font whenever a CJK language is selected, so the text displays correctly no matter which region's client you run.

### New: Settings Profiles

Nem: Healer Alerts now supports saved settings profiles. Save multiple configurations and switch between them per character from the new Profiles tab (`/nha` → Profiles). Copy settings from another profile, export a profile to a shareable string, or import one a friend sends you. Your existing settings carry over automatically as your "Default" profile — nothing is lost.

### Options Panel — Rebuilt on the Shared Framework

The options panel has been rebuilt on the shared Nem framework and organized into General, Audio, Visual, and Profiles tabs, matching Nem: Pet Alerts for a consistent look across the suite. Everything from the old single-page layout is still here, with several new controls:

**Font Outline.** Choose how alert text is outlined — None, Outline, or Thick Outline (General → Typography).

**Output Channel.** Route the addon's sounds through any audio channel — Master, Music, Effects, Ambience, or Dialog (Audio → Global Audio Settings) — so you can balance alert volume independently from the rest of the game.

**Flash Style.** The old Flash Animation on/off toggle is now a Flash Style dropdown on the Visual tab — pick Static (no flashing), Subtle Fade, or Intense Pulse.

### Restoration Shaman — Unleash Life Alert Reworded

The alert that fires while your Unleash Life buff is up no longer tells you to cast Riptide. Because that buff can just as well empower Healing Wave or Chain Heal, the alert now reads `* CONSUME UNLEASH LIFE *` — a reminder to spend the buff while leaving the spell choice to you. The Traditional Chinese voice cues for the Unleash Life alerts were re-recorded to use the updated term (生命流溢).

## v12.0.25 — June 4, 2026

### Holy Priest — New Spec Support

Holy Priest is now fully supported, rebuilt from the ground up and event-driven.

**Raid-frame glows:** Renew (light green, highest priority) and Prayer of Mending (gold, hopping along as the buff bounces). Both clear the moment combat ends.

**Prayer of Mending Ready.** `* PRAYER OF MENDING *` in bright yellow (#FFF500), defaulting to "Priest: Prayer of Mending." Fires the moment any charge is available and re-arms as each charge returns. Casting PoM silences it for the haste-scaled cooldown, so the timing stays accurate through Bloodlust and trinket procs and on either hero spec.

**Holy Word alerts.** Two new readiness alerts:

- **Holy Word: Serenity Ready.** `* SERENITY *` in teal (#00FFE0), defaulting to "Priest: Serenity." Fires when Serenity comes off cooldown in combat, or at combat entry if already ready.
- **Holy Word: Sanctify Ready.** `* SANCTIFY *` in orange (#FF9900), defaulting to "Priest: Sanctify." Same shape as Serenity.

Both fire at the true ready moment in every build. Holy Word cooldowns shrink as you cast (Serenity from Flash Heal, Sanctify from Prayer of Healing), and the alerts track that reduction exactly, including Apotheosis (which also grants a bonus charge) and the Oracle and Archon hero talents (Prophet's Insight, Energy Cycle, Power Surge's auto-Halos, Eternal Sanctity), plus Surge of Light instant casts. Timing holds up in Mythic+, where the game hides charge data from addons. `/nha hwlog` measures real cast intervals against the prediction.

### Discipline Priest — Four New Alerts

Four new alerts, two gated to the Voidweaver hero talent:

- **Penance Charges Capped.** `* PENANCE CHARGES *` in soft gold (#F4D451). Fires at 2/2 charges; casting Penance re-arms it. Defaults to "Priest: Penance."
- **Power Word: Radiance Charges Capped.** `* RADIANCE CHARGES *` in warm gold (#FFD47C). Fires at 2/2 charges. Defaults to "Priest: Radiance."
- **Mind Blast Ready (Voidweaver).** `* MIND BLAST *` in lavender (#AB7CFF). Fires when Mind Blast comes off cooldown. Dormant on non-Voidweaver builds. Defaults to "Priest: Mind Blast."
- **Entropic Rift Active (Voidweaver).** `* RIFT OPEN *` in deep violet (#7C51D4) with countdown timer. Fires when your rift opens. Dormant on non-Voidweaver builds. Defaults to "Priest: Entropic Rift."

Power Word: Shield Ready is hidden in the test-mode preview since it shares a slot with Cast Void Shield; live combat behavior is unchanged.

### Mistweaver Monk

**Thunder Focus Tea Ready.** A new normal-priority alert fires the moment TFT comes off cooldown in combat, and at combat entry if it's already ready. `* THUNDER FOCUS TEA *` in light blue (#4AABFF), defaulting to "Monk: Thunder Focus Tea." It adapts to your hero tree: with **Heart of the Jade Serpent** it times to TFT's 24-second window, and with **Endless Draught** it tracks the second charge and re-fires as either replenishes. Casting TFT silences it for the predicted cooldown, so you get one clean cue per usable window. `/nha tftlog` measures real intervals against the prediction.

**Raid-frame glows clear on combat end.** The Renewing Mist and Enveloping Mist glows could stay lit after combat even once the HoT fell off. Combat exit now sweeps them clean, matching the Resto Druid behavior.

### Restoration Druid

**Swiftmend Ready alert.** Fires when Swiftmend reaches max charges in combat (1 without Prosperity, 2 with). `* SWIFTMEND READY *` in blued-gunmetal with the "Druid: Swiftmend" voice cue; casting Swiftmend re-arms it. Voice defaults also updated: Tree of Life Ready plays "Druid: Tree of Life" and Cast Lifebloom plays "Druid: Lifebloom Missing." `/nha smlog` measures real cast intervals against the prediction.

**Fixes:**

- **No more mid-cooldown false fires.** A post-cast suppression window keeps transient readings from flipping the alert during the cooldown.
- **Wild Growth tier bonus detection fixed.** The Sprouts of the Luminous Bloom 4-piece bonus wasn't reliably detected, firing the Wild Growth Ready alert slightly late on set wearers.
- **Reforestation prediction stays in sync.** Swiftmend timing no longer drifts when Reforestation is dispelled or expires unused; it resyncs from the live buff.
- **Mythic+ hardening.** Resto Druid's alerts no longer go silent when M+ taint makes a value unreadable, and a fix to Reforestation stops a flood of Lua errors that could hit ~46 per pull. Glow updates during Soul of the Forest windows are also lighter on CPU.

### Sounds

Seven new spec-specific voice cues, wired up as defaults for the new alerts above:

- **Monk:** Thunder Focus Tea.
- **Priest:** Penance, Radiance, Mind Blast, Entropic Rift, Serenity, Sanctify.

The full 15-sound generic pack is also restored: Bell, Lamp, Ping, and Redfox were already present; Bleeper, Drums, Heartbeat Single, Metal Gear Spotted, Oh No, Robot Blip, Sharp Punch, Shotgun, Sonar, Sonarr, and Water Drop are back alongside them.

**Sound picker polish:**

- **Per-class filter.** Each sound dropdown's Class TTS section now shows only the active spec's class cues, instead of every class pack.
- **Grouping and width.** Spec cues sit under a **Class TTS** header and generic tones under **Generic**, alphabetical within each, and the dropdowns now match the Alert Font picker's width and scroll height so the full list no longer overflows the panel.

### All Specs — Alert Layout

- **Uniform alert grid.** Every healer's alert stack now uses one shared vertical grid: the top alert starts in the same spot for all specs and each below steps down evenly. Most specs shift only a few pixels; the visible change is Holy Priest, whose stack moved up a full row to line up with the others, where it had been overlapping centered proc art like Benediction and Surge of Light. Your saved alert-frame position is untouched.
- **Spacing scales with Font Size.** The gap between stacked alerts (and each countdown timer) now scales with your chosen Font Size instead of being fixed, so the stack looks right at any size.
- **Font Size slider applies live.** Drag it and the alert frame updates in place, no `/reload` needed.

### All Specs — Alert Behavior

Alert text now disappears when you leave combat, matching how the raid-frame glows already cleared; re-entering combat with the same condition still active brings it back immediately with no sound re-fire. Alert sounds also no longer replay at the start of every pull for conditions that were already true when the last pull ended (for example, Thunder Focus Tea sitting off cooldown). Sounds now fire only when an alert is genuinely new.

### All Specs — Voice Cue Overlap

Voice cues no longer talk over each other; the chorus at pull is cut to one at a time. Short tones (Bell, Lamp, Ping, Redfox) still layer freely.

- **One voice at a time.** When multiple voice cues fire together, only the highest-priority one speaks.
- **A beat between cues.** A short gap separates back-to-back cues; critical-priority cues bypass it.
- **One cue at the pull.** In the first 1.5 seconds of combat, only the single highest-priority cue plays.
- **No instant repeats.** A given alert won't speak again within 4 seconds of itself.

### Core — Performance and Stability

The addon is now genuinely idle between events when no alerts are active:

- **Event-driven, no background ticker.** The old repeating timer is gone; fully supported specs do zero background work between events, and the alert display only runs its update loop while something is showing.
- **Snappier activation.** Faster response when you switch specs, change zones, or the roster shifts. Steady-state behavior is unchanged.
- **Scrollbar crash fixed.** Clicking the page-up/page-down zones of the options scrollbar could throw an error and lock it until reload. Fixed.
- **Per-spec error isolation.** If one spec's evaluation errors, only that spec goes quiet for the session; every other alert keeps firing.

---

## v12.0.24 — May 9, 2026

### Restoration Druid, Mistweaver Monk, Discipline Priest — Alert Layout Standardized

Every alert across the three fully-supported specs now sits on a uniform 25-pixel grid, anchored to the same top position. Previously each spec had its own spacing — Druid ran 20-46 px between rows because slots were reserved for countdown numbers, while Monk and Disc used 30 px. Now the suite is consistent: alerts stack tightly and predictably, and adding or removing an alert from any spec slides the rest cleanly into place.

As part of this, the Lifebloom Expiring and Soul of the Forest countdown numbers have been removed from Restoration Druid. Neither the other Druid alerts nor any alert on Mistweaver or Discipline shipped a countdown, so the two timer rows were the only thing breaking the visual rhythm of the stack. If you'd previously toggled the LB or SOTF timer off in the saved variables, that setting is quietly cleared on first load — the timers no longer exist either way.

Discipline Priest's three alerts have also been reordered top-to-bottom: Spread Atonement, Cast Void Shield, Power Word: Shield Ready. Atonement coverage is the moment-to-moment decision a Disc priest makes most often, so it now occupies the top slot with the other specs' top-priority alerts (Tree of Life, Renewing Mist).

### Discipline Priest — Phantom Alerts on Combat Re-entry Fixed

The "Power Word: Shield Ready" and "Cast Void Shield" alerts no longer fire spuriously when you re-enter combat with PWS or VS already established. Previously, if PWS was on cooldown when combat ended and the cooldown expired during the downtime, the alert would replay the moment combat started again — even though nothing had actually changed in your rotation. Same problem if a Void Shield proc was sitting up across a combat boundary. The alerts now only fire when the readiness or proc state genuinely transitions *during* a fight; opener alerts on a fresh pull (PWS never cast, no carry-over state) still play normally.

### Sounds — Spec-Specific Voice Sounds Added

The bundled sound library has been overhauled with new spec-specific voice cues. Restoration Druid, Mistweaver Monk, and Discipline Priest now ship with dedicated sounds for each of their alerts — for example, the Lifebloom Expiring alert plays a "Lifebloom Expiring" cue by default instead of a generic chime. Defaults for all three specs have been updated to use these new sounds out of the box. **On first load after this update, your saved sound choices for Restoration Druid, Mistweaver Monk, and Discipline Priest will be reset once** so you pick up the new spec-specific defaults — if you'd customized any of those alerts to a different sound previously, you'll need to set it again from the dropdown.

The sound dropdown now groups the new cues under their class, e.g. **Druid: Lifebloom Expiring**, **Monk: Renewing Mist**, **Priest: Void Shield**. Several extra sounds (Druid: Swiftmend, Druid: Tree of Life, Priest: Atonement, etc.) are registered and available to pick even though no alert defaults to them yet — you can wire them up to any alert via the Sound dropdown.

The four generic sounds (Bell, Lamp, Ping, Redfox) remain available for any spec that hasn't yet had voice cues added (Holy Paladin, Holy Priest, Restoration Shaman, Preservation Evoker).

### All Specs — Alerts Now Suppressed When Solo

Healer alerts and raid-frame glows are now silent unless you're in a party or raid. Fighting a few mobs solo as a healer no longer triggers any alert, glow, or sound — the addon stays out of your way until there's actually someone to heal. The instant you join (or leave) a group, alerts pick up (or clear) automatically. Test mode still works while solo so you can preview alerts and position the frame as before.

### Options Panel — Layout & Theming Polish

A pass over the options panel cleaning up alignment, spacing, and theming inconsistencies. Pure visual polish — no behavior changes.

- **Display section reorganized.** The **Alert Font** dropdown has moved from Alert Options up to the Display section, sitting directly beneath Font Size and lining up with the Sound dropdowns. The redundant **Alert Text Scale** slider has been removed entirely — Font Size already does the same job. Existing font choices are preserved; any saved Scale value is quietly cleared on first load.
- **Class-colored text inputs.** Every text input on the panel now renders in your active spec's class color, matching the slider value field, section borders, and scrollbar thumb. Spec-helper numeric inputs and the alert text override boxes were previously plain white — they now retint with the rest of the panel on spec change.
- **Bottom button alignment.** The four buttons (Test, Unlock Frame, Center Position, Restore Defaults) are now uniform width and remain perfectly centered as a group.
- **Scrollbar flush with section bottom.** When scrolled all the way down, the bottom of the Alert Options box now lines up exactly with the scrollbar track — the previous ~20px gap is gone.
- **Right-column alignment.** Font Size slider and Alert Font label/dropdown now line up cleanly with the right-column alert checkboxes below them.
- **Numeric input centering.** Labels and edit boxes on every numeric input in Alert Options now share a vertical center line, matching the Nem: Pet Alerts look.
- **Tighter Alert Options spacing.** The oversized gap between numeric inputs and alert text fields has been tightened, controlled by a single shared value so all current and future specs space consistently.

### Discipline Priest — Full Rewrite (Event-Driven, CUF Glows)

Discipline Priest has been rebuilt from the ground up to match the architecture of Mistweaver Monk and Restoration Druid. All polling and background tickers are gone. Every alert reacts to in-game events as they happen.

**Raid frame glows:**

- **Void Shield (highest priority).** Any group member with an active Void Shield absorb gets a purple glow. Suppresses the Atonement glow while present.
- **Atonement.** Any group member with your Atonement gets a glow. Coverage threshold is configurable per-mode (dungeons vs. raids), same system as Mistweaver's Renewing Mist counter.

**Text alerts:**

- **Atonement coverage low.** Fires when your active Atonement count drops below your configured threshold.
- **Cast Void Shield.** Fires when Master the Darkness procs, signalling your next PW:S will become a Void Shield. Won't appear while PW:S is on cooldown — VS requires a castable PW:S, so showing it during the CD serves no purpose.
- **Power Word: Shield ready.** Fires when PW:S is off cooldown. Suppressed while Cast Void Shield is active — the two alerts are mutually exclusive.

When either VS or PW:S is cast, the PW:S ready alert holds off for the full haste-modified cooldown before returning. Works correctly for both self and group-target casts.

**All alerts are combat-only.**

### Discipline Priest — Performance

Added `/nha perf on`, `/nha perf off`, and `/nha perf` (mid-fight peek), matching Mistweaver Monk and Restoration Druid. Block breakdown: ATON / VS / PWS / END. CUF glow attribution: vs / aton / none / disabled.

### Discipline Priest — Bug Fixes

- **Crash on cooldown field access in M+.** A Lua error was firing 160 times per pull in M+ and rated PvP, breaking all alerts. Cooldown detection is now event-driven and doesn't trigger it.
- **Crash on haste read in M+.** The haste reading the addon depends on was erroring in M+ and rated PvP. Now protected with a 7.5s baseline fallback.
- **PW:S alert not clearing after cast.** The ready alert was persisting because the crash above prevented the cooldown timer from starting. Both VS and PW:S casts now clear the alert and start the timer immediately.
- **PW:S alert firing immediately after casting Void Shield on a group member.** VS on yourself cleared correctly; VS on a group member did not. VS consumption is now detected via the PW:S texture reverting, which works for both cast targets.
- **PW:S alert firing while the spell was still on cooldown.** Talents like Borrowed Time weren't reflected in the haste-calculated timer, so it could expire early. The cooldown duration is now read directly from the game API, which includes all talent and set-bonus modifiers.
- **Lua error comparing a protected cooldown value in M+.** A `> 0` check on a protected API value threw in competitive content. The comparison is now taint-safe.
- **Cast Void Shield alert missing procs in raid.** Talent or set-bonus changes that shortened PW:S's cooldown between casts weren't always picked up. The cooldown now self-corrects on every cast, with a fallback to the event-driven tracker in M+ / rated PvP.

### Discipline Priest — PW:S Cooldown Prediction

The "Power Word: Shield Ready" alert now fires accurately for Oracle Disc Priests in Mythic+. Two things were wrong before: the addon assumed the base 7.5s cooldown for everyone and ignored the **Waste No Time** talent's 1.5s reduction, and in M+ the haste reading the addon depends on goes unreadable in combat — silently falling through to 0% haste. With ~10% haste and Waste No Time taken, the alert was firing roughly half a second late on every PW:S cast. Both are fixed.

Talent state is now detected on login, spec change, and any talent edit, with a brief re-check to catch zone-transition timing. Haste is cached from a clean reading and the cache is used whenever the live reading is unreadable, so the prediction stays correct throughout an M+ run. Non-Oracle Disc players see no change.

A second fix in the same area: Cast Void Shield could pop briefly while PW:S was still on cooldown right after a cast. The cooldown sweep now waits for the cast's own timer to finish instead of overriding it.

Trade-off on the cached haste: mid-combat haste changes (Bloodlust, trinket procs) won't be reflected until the next clean reading. The error window is small.

---

## v12.0.23 — May 3, 2026

### Restoration Druid — Full Ticker Elimination

Restoration Druid is now fully event-driven, matching the architecture improvements made to Mistweaver Monk in v12.0.22. The 0.25s background polling ticker has been removed entirely.

### Restoration Druid — Soul of the Forest Raid Frame Glows Reworked

The SOTF boosted Rejuvenation and Germination raid frame glows have been rebuilt from scratch. In practice, the previous implementation only glowed one target at a time — if you spent three SOTF procs on different group members, only the most recent one would show a glow. All three frames now glow simultaneously and independently for the full duration of each buff.

**What's fixed:**

- **Multiple targets now glow at the same time.** Spending SOTF on several group members in a row correctly lights up all of their frames at once.
- **False glows eliminated.** Frames could glow immediately on a SOTF proc, before casting a Rejuv or Germination. Fixed.
- **Glows clear properly between combat encounters.** When you leave combat, all SOTF glows clear immediately. If you re-enter combat and the empowered Rejuv or Germination is still ticking on a target, the glow comes back automatically.
- **Fixed a crash that was breaking all alerts.** A code ordering issue in the Lifebloom glow system was causing a startup error that silently disabled the entire Druid module. No alerts or sounds would fire at all until a `/reload`. This is fixed.

### Restoration Druid — Lifebloom Raid Frame Glow Improvements

The Lifebloom pandemic glow (the border that lights up when your Lifebloom is about to expire) now correctly finds the right raid frame even when the target is also your current target or focus. Previously it could silently fail to glow in those situations.

### Restoration Druid — Performance

Swiftmend casts now trigger one alert check instead of three. The two extra checks fired at 0.1s and 0.3s after every Swiftmend and were redundant — WoW's own buff events already handle the same job. No visible change to alert timing.

### Restoration Druid — Bug Fixes

- **Abundance alert firing too early.** The Rejuv/Germination counter was inflated if your target or focus was also a party member — the same player counted twice. Fixed by tracking canonical group tokens only.
- **Wild Growth alert missing at combat start.** The alert appeared correctly once WG had been used at least once, but was silent on the combat opener when WG was already off cooldown. The sound now plays correctly at pull when WG is ready to use.

---

## v12.0.22 — May 2, 2026

### Mistweaver Monk — Major Performance Improvements

Removed background polling entirely from the Mistweaver module. The addon no longer runs a repeating check every 0.25 seconds — every detection now reacts to in-game events as they happen. In practical terms: zero idle CPU cost between pulls, and noticeably less CPU impact during heavy combat.

**Soothing Mist changes:**
- The addon now detects your Soothing Mist channel target the moment you start casting, via WoW's spell cast events. Mouseover macro target switches are handled correctly — if you retarget mid-channel, the old target is released and the new one is picked up after a brief delay.
- The Enveloping Mist alert clears the instant EM lands on your target, rather than waiting for the next evaluation cycle.

**Raid frame glows:**
- Raid frame glow updates no longer run on a timer. Buff changes trigger a deferred update that fires on the next game frame instead. Multiple buff changes on the same frame within one render frame are collapsed into a single update pass — same visual result, less CPU work.

**Other removals:**
- Removed a background Renewing Mist tracking system that was carrying dead code since v12.0.20 and doing work with no visible effect.

**Measured CPU results (20-person raid):**

| | Before | After |
|---|---|---|
| Average CPU | 3.48% | **0.40%** |
| Encounter CPU | 6.07% | **5.33%** |
| Peak CPU | 21.45% | **13.92%** |

### New: `/nha env` command

Snapshot diagnostic for the Enveloping Mist alert. If the alert is misbehaving, run this command and check the output — it shows your active SM target, whether the EM check passed, and current alert state.

---

## v12.0.21 — May 1, 2026

### Mistweaver Monk — Enveloping Mist Raid Frame Glow

Enveloping Mist now lights up raid frames the same way Renewing Mist already did. Priority stacking: if a unit has both EM and RM, the frame shows the EM color. Let EM expire and it falls back to the RM color.

| Priority | Buff | Color |
|---|---|---|
| 1 | Enveloping Mist | Pale yellow |
| 2 | Renewing Mist | Mint green |

### Mistweaver Monk — Enveloping Mist Alert Noise Reduction

The "missing EM on Soothing Mist target" alert used to fire during quick half-second spot heals, which created unnecessary noise in raid. It now requires you to be on the same target for **3 seconds** before the alert fires. Quick taps stay silent. Switching targets mid-channel resets the timer cleanly.

### Mistweaver Monk — Performance

Several CPU improvements that compound into a meaningful reduction in Mistweaver's footprint:

- **Soothing Mist target caching** — instead of scanning all group members every tick to find your channel target, the addon remembers the target and validates it cheaply. Cache clears automatically on channel end or retarget.
- **Renewing Mist scan rate reduced** — the RM coverage check runs 20% less often. Alert latency stays well under a second, so you won't notice.
- **Batched raid frame refreshes** — multiple buff changes for the same frame now batch into one update per 0.25 seconds, eliminating the CPU spikes that could occur during heavy pulls.
- **Out-of-combat scanning disabled** — the addon no longer processes food, flasks, and world buffs applied while sitting in the raid lobby waiting for a pull. Scanning resumes on combat enter with a fresh sweep, so pre-applied auras still light up the moment the pull starts.

### New: `/nha perf` command (Mistweaver)

Performance measurement tool, previously only available for Resto Druid. Same usage: `/nha perf on` to start, `/nha perf` to peek mid-fight, `/nha perf off` to stop and print the report.

---

## v12.0.20 — April 28, 2026

### All Specs — Individual Buff Icon Glows Removed

A WoW 12.0.5 patch broke the ability to glow individual buff icons on default raid and party frames. Since that patch, per-icon glows were only working on your Target and Focus frames — not where you're actually watching during a pull. This update removes the broken per-icon glow system entirely.

The **"Glow Raid Frames"** toggle in the options panel replaces the old "Icon Glow" checkbox, and points to the whole-frame border glow that actually works on default Blizzard raid frames. If you had icon glows disabled before this update, the new setting carries that preference forward automatically.

**Removed per-spec icon glows:**
- Mistweaver Monk — Soothing Mist icon glow, Enveloping Mist icon glow
- Resto Druid — Empowered Regrowth icon glow (and the `/nha trace` debug command)
- Disc Priest — Atonement icon glow, Void Shield icon glow

**What stays:**
- Resto Druid — Lifebloom pandemic glow + Soul of the Forest boosted Rejuv/Germination glow on raid frames
- Mistweaver Monk — Renewing Mist full-duration glow on raid frames

### Restoration Druid — Bug Fix

Fixed a Lua error that was spamming ~13,000 times during M+ runs. Caused by WoW's secret value restrictions in dungeons — certain aura data looks readable but crashes when accessed. No gameplay impact; the error spam is gone.

### Restoration Druid — Brighter Alert Colors

All six Druid alert colors updated to brighter neon variants for better screen visibility.

| Alert | Old Color | New Color |
|---|---|---|
| Lifebloom Expiring | `#24A148` | `#00FF66` |
| Cast Lifebloom | `#24A148` | `#00FF66` |
| Soul of the Forest | `#00E5C0` | `#00FFE5` |
| Wild Growth Ready | `#A6E22E` | `#B6FF00` |
| Reforestation | `#3498DB` | `#00BFFF` |
| Abundance | `#FFD100` | `#FFF200` |

### Mistweaver Monk — Performance

Same performance improvements from the Resto Druid update now applied to Mistweaver. The Renewing Mist coverage check previously scanned every group member every tick regardless of result. It now stops early once it has enough RMs to clear the threshold, and caches the result between checks. CPU cost in raid drops significantly.

---

## v12.0.19 — April 26, 2026

### Restoration Druid — Raid Frame Glows Return

Lifebloom and Soul of the Forest glows now show up on **default Blizzard raid and party frames**. Since patch 12.0.5 these glows only worked on Target and Focus frames. Two conditions are supported:

- **Lifebloom in its pandemic window** — green border glow
- **Rejuvenation or Germination boosted by Soul of the Forest** — cyan border glow

If both conditions apply to the same unit, Lifebloom takes priority.

The glow is a thick, animated border around the entire raid frame — different from the per-icon glow that used to appear on Target/Focus, but this is the only option that works on default raid frames after Blizzard's 12.0.5 changes. If you were using the `LifebloomGlow` addon to fill this gap, you can remove it — this update covers the same case and adds SOTF detection on top.

**New: `/nha cufglow`** — diagnostic command if a glow doesn't appear when expected. Prints hook status, tracked frames, and what auras the addon can see on each unit.

**Bug fixes:**
- Fixed the first Lifebloom cast after a `/reload` not glowing at pandemic. Subsequent casts worked fine, but the very first one of a session would silently miss.
- Fixed Soul of the Forest boosted Rejuv/Germination never glowing any raid frames.
- Fixed a Lua error burst (~23 errors) after Wild Growth casts in M+.

### Restoration Druid — Performance

Major CPU reduction for Resto Druid. The addon was using significantly more CPU than necessary in raid, enough to cause visible stutter on heavy pulls. After this update it uses roughly **8× less CPU** and the stutter is gone.

**Bug fixes:**
- Fixed a Lua error when running `/nha debug` while in a chat window, M+, or arena.
- Fixed a Lua error that could fire repeatedly while targeting a boss in raid.

**New: `/nha perf`** — measures how much work the addon is doing in combat. Run `/nha perf on` at pull, then `/nha perf off` after the fight to see a report.

---

## v12.0.18 — April 25, 2026

### Internal Cleanup — No Gameplay Changes

Behind-the-scenes refactor to bring Nem: Healer Alerts and its sister addon Nem: Pet Alerts into alignment. Same alerts, same triggers, same sounds, same display. This makes future maintenance and bug fixes cheaper across both addons.

**Small visible changes:**
- The login greeting message ("Loaded. Type /nha for options.") has been removed — the addon loads silently. Use `/nha status` to check state.
- Spec-switch chat messages ("Alerts paused" / "Alerts active") removed, for consistency with Nem: Pet Alerts.
- `/nha debug` now prints class, active spec, enabled state, group status, and glow hook state.
- If a sound is enabled but the requested sound file is missing, the addon now falls back to playing the bundled RobotBlip sound instead of playing nothing.

---

## v12.0.17 — April 21, 2026

### Bug Fix — All Specs Broken in 12.0.5

A WoW 12.0.5 patch removed an internal Blizzard function the addon was hooking into at login. This caused a crash at startup that left the addon in a broken state for **all specs**, showing "Spec Not Supported" in the options panel even on supported healers. Fixed.

---

## v12.0.16 — April 19, 2026

### Mistweaver Monk — Jade Statue Alerts Removed

After extensive live testing, the two Jade Serpent Statue alerts ("Place Jade Statue" and "Statue Idle") have been removed. WoW's API restrictions in M+ combat made both alerts unreliable — the game blocks access to the data needed to detect statue placement and statue activity in M+, causing false positives even when the statue was working correctly. The alerts were producing more noise than signal and have been cut.

The remaining Mistweaver module is now focused entirely on what works reliably: Spread Renewing Mist and Enveloping Mist alerts, with raid-frame and icon glows for RM, EM, and your active Soothing Mist channel.

### Mistweaver Monk — Soothing Mist Icon Glow (New)

A new icon glow appears on buff frames while your Soothing Mist channel is active on a target — a clean visual indicator of your current SM target for the full duration of the channel.

### Mistweaver Monk — Renewing Mist Threshold Options

Two new inputs in the options panel let you set how many Renewing Mists you want active before the "low coverage" alert clears:

- **Target (Party)** — for dungeons, default 2
- **Target (Raid)** — for raid, default 4

Changes take effect immediately without a reload.

---

## v12.0.15 — April 18, 2026

### Options Panel — Alert Options Section (New)

A new fourth section in the options panel — **Alert Options** — consolidates spec-specific settings in one place:

- **Font picker** moved here from the Display section.
- **Spec-specific options** now live here with a proper layout (previously crammed into the right column of the Display section).
- **Alert text editors** — every alert has an editable text box. Changes apply live. Clearing a box resets it to the built-in default text. Saved per character.
- **Restore Defaults button** — resets all alert colors, texts, font, scale, and frame position back to built-in defaults.

**Reset Position** renamed to **Center Position**.

### Restoration Druid — Alert Options

- Lifebloom timer and SOTF timer checkboxes now sit on a single row.
- **Abundance Count** is now user-configurable (range 7–12, default 7). Controls how many Rejuvs + Germinations are required before the Abundance alert fires.
- Alert text editors available for all six Druid alerts.

### Restoration Druid — Sound Changes

- Wild Growth Ready: Lamp → **Redfox**
- Abundance (Cast Regrowth): Ping → **Lamp**
- Lifebloom Expiring (Bell) and Soul of the Forest (Ping) unchanged

---

## v12.0.14 — April 18, 2026

### Mistweaver Monk — Cleanup

Removed two early-development alerts that weren't working well in practice:

- **Zen Spheres** alert removed
- **Shielun's Appeal** stack counter removed

Default sounds adjusted: Enveloping Mist → Bell; all Jade Statue sounds irrelevant (alerts removed in v12.0.16).

---

## v12.0.13 — April 18, 2026

### Mistweaver Monk — Bug Fixes

- **Fixed chat spam** — the addon was printing debug messages to chat on every evaluation tick during combat. Removed.
- **Fixed false "Place Jade Statue" alert in M+** — WoW's M+ API restrictions were causing the addon to lose track of a correctly-placed statue, then re-alert incorrectly. Fixed by preserving the known placement state set by the cast event rather than overriding it with a tainted scan result.

---

## v12.0.12 — April 18, 2026

### Restoration Druid — New Alerts

**Cast Lifebloom** — fires in combat when no group member has your Lifebloom active. Companions the existing Lifebloom Expiring alert: Expiring tells you it's about to fall off, Cast Lifebloom tells you it's already gone. The two alerts share the same screen position and are mutually exclusive — only one shows at a time.

**Abundance: Cast Regrowth** — fires when you have the Abundance talent and your combined Rejuvenation + Germination count across the group reaches 7 or more. At that point, Abundance makes Regrowth cheaper and more likely to crit. Won't appear if you haven't specced Abundance.

**Wild Growth — Smart Cooldown Tracking** — the Wild Growth Ready alert now accounts for your actual talent build and gear:
- **Early Spring** hero talent shortens the cooldown and is detected automatically.
- **Sprouts of the Luminous Bloom 4-piece tier set** shortens it further in PvE, or by a lesser amount in arenas.
- When cooldown data is directly available (outside M+/rated content), the addon uses the real value.

Gear and talent changes are picked up in real time — no reload needed.

### Restoration Druid — Minor Text Changes

- Reforestation alert: `* TREE OF LIFE NEXT SWIFTMEND *` → `* TREE: NEXT SWIFTMEND *`
- Abundance alert: `* ABUNDANCE - CAST REGROWTH *` → `* ABUNDANCE: CAST REGROWTH *`
- Cast Lifebloom no longer plays a sound by default.

### Options Panel — Layout Fixes

- Fixed the right-side panel being clipped off-screen in the WoW Settings UI.
- Removed redundant slider labels and tightened up spacing throughout.

---

## v12.0.11 — April 14, 2026

### Mistweaver Monk — Jade Serpent Statue Alerts (New)

Two new alerts for Mistweaver Monks with the Jade Serpent Statue talent:

- **Place Jade Statue** — fires in combat when no statue is placed. Catches forgotten placements after dying, rezoning, or the 15-minute duration expiring.
- **Statue Out of Range** — fires when you're channeling Soothing Mist but the statue isn't healing your target, indicating a line-of-sight or range issue. Includes a 0.5s grace period at channel start.

Both alerts only appear if you have the Jade Serpent Statue talent selected. Won't fire if you've chosen Jade Infusion instead.

> **Note:** These alerts were removed in v12.0.16 due to unreliable detection in M+ combat.

### Spec Availability

Holy Priest, Holy Paladin, Preservation Evoker, and Restoration Shaman have been temporarily disabled until their implementation is complete. Previously these spec files loaded but did nothing, causing user confusion.

---

## v12.0.10 — April 12, 2026

### Options Panel

- Non-healer specs (Windwalker, Shadow Priest, etc.) now show a clean "Spec Not Supported" message instead of a blank or broken panel.
- All unsupported specs show the same unified message regardless of class.

---

## v12.0.9 — April 10, 2026

### Rename: Nem: HoT Alerts → Nem: Healer Alerts

The addon has been renamed to better reflect what it actually does — it tracks far more than just Heal over Time effects (beacons, procs, cooldowns, shields, and more). No gameplay changes.

**Your saved settings carry over automatically.** No action needed.

New slash command: `/healeralerts` (old `/hotalerts` still works as a legacy alias).

### All Healer Specs Now Supported

**Discipline Priest (new)**
- Atonement Expiring — alerts when your soonest Atonement is about to fall off, with countdown timer
- Cast Void Shield — alerts when Master the Darkness procs

**Holy Priest (new)**
- Prayer of Mending — alerts when you have no Prayer of Mending bouncing on any group member

**Preservation Evoker (new)**
- Reversion Low — alerts when your Reversion coverage drops below threshold (configurable for dungeons vs. raids)

**Mistweaver Monk (new)**
- Renewing Mist Low — alerts when RM coverage drops below threshold (configurable for dungeons vs. raids)
- Enveloping Mist — alerts when you're channeling Soothing Mist on a target that doesn't have Enveloping Mist

**Holy Paladin (new)**
- Beacon Missing — alerts when no Beacon variant is active on any group member
- Eternal Flame — optional low-coverage alert (off by default)

**Restoration Shaman (new)**
- Earth Shield Missing — alerts when Earth Shield isn't active on anyone
- Riptide Low — alerts when Riptide coverage drops below threshold

**Architecture:** each healer spec is now a fully independent file. Adding or changing one spec can never affect another. Druid players will notice no difference from v12.0.8.

---

## v12.0.8 — April 6, 2026

### Bug Fixes

- Alerts no longer fire when playing non-Restoration Druid specs (Balance, Feral, Guardian)
- Switching away from Restoration now immediately clears all alerts and glows
- Zone transitions in an off-spec no longer cause stale alerts to appear

---

## v12.0.7 — April 5, 2026

### Options Panel

- Panel now themes dynamically per healer class (Druid orange, Priest white, Evoker teal, Shaman blue, Monk green, Paladin pink)
- Non-healer classes see a clear "Class Not Supported" overlay listing what is supported

---

## v12.0.6 — April 5, 2026

### Bug Fix

Fixed a crash in M+ and rated content caused by a WoW API change in patch 12.0.5.

---

## v12.0.5 — April 4, 2026

### New Features

**Wild Growth Ready alert** — shows when Wild Growth is off cooldown (combat only). Falls back to cast tracking in M+ and rated content where cooldown data is restricted.

**Reforestation / Tree of Life alert** — shows after your 3rd Swiftmend, reminding you the next one will proc Tree of Life. Hides automatically if you unspec the talent.

**Empowered Regrowth glow** — Regrowth icons on party frames glow when cast with Soul of the Forest active. Clears when overwritten by a normal Regrowth.

Alert display order updated: Tree of Life (top) → Wild Growth → Soul of the Forest → Lifebloom (bottom).

SOTF alert text changed from "CAST REJUV" to "SOUL OF THE FOREST."

Two new bundled sounds: Lamp and Redfox (15 total). All four alerts now have individual color pickers.

### Bug Fixes

- Numerous fixes for Wild Growth cooldown tracking, Reforestation talent detection, and Empowered Regrowth glow reliability
- Death now properly clears all alert state
- Test mode now shows all four alerts

---

## v12.0.4 — April 2, 2026

### Bug Fixes

- Test mode countdown timers now display correctly
- Options panel spacing fixed to match Nem: Pet Alerts layout

---

## v12.0.3 — April 2, 2026

### Performance

Major CPU reduction for raids and battlegrounds. Most noticeable when joining a 40-player group.

### Bug Fixes

- SOTF alert no longer gets stuck when the proc expires without casting
- Lifebloom icon glow now fires correctly when targeting an enemy
- Background ticker no longer runs after disabling the addon
- SOTF alert state clears properly when the alert is toggled off mid-session
- Fixed a crash during startup if glow cleanup ran before glow tables were created
- Alerts clear on death and re-evaluate on resurrect
- SOTF alert clears immediately on Rejuv cast
- Bell and Ping sounds now work without LibSharedMedia installed

---

## v12.0.2 — April 1, 2026

### Bug Fixes

- All alerts and sounds now work reliably in M+ and rated combat
- SOTF detection falls back to cast tracking when the aura API is restricted in combat
- SOTF timer starts immediately on Swiftmend cast
- SOTF alert persists when entering combat with the proc already active

### Slash Commands

Added: `/nha on`, `/nha off`, `/nha toggle`, `/nha status`, `/nha version`, `/nha reset`, `/nha unlock`

All commands also available via `/healeralerts` (and `/hotalerts` as a legacy alias).

---

## v12.0.1 — March 31, 2026

**Initial release** of Nem: Healer Alerts (originally Nem: HoT Alerts).

Restoration Druid support: Lifebloom pandemic tracking and Soul of the Forest proc alerts, with countdown timers, icon glows, configurable sounds, and a full options panel. Part of the Nem addon suite.
