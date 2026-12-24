# Changelog

## v2.81
* suppress false damage warnings caused by temporary threat percentage spikes during tank swaps when neither the player's nor the previous tank's threat amount has changed
* update bundled libraries
* fix the threat meter moving off-screen after locking the window and reloading the UI
* preserve the window's anchor position when changing the WoW UI scale or TC2 scale and migrate existing saved positions
* limit screen clamping to unlocked windows and use scale-independent ranges for the position sliders
* fix anchor movement and threat bar alignment while resizing the window
* prevent the header from overlapping threat bars at screen edges and recover from interrupted resizing
* synchronize mouse resizing limits with the size sliders and refresh configuration values after moving or resizing
* hide threat bars that no longer fit after resizing and fix errors when no bars fit

## v2.80
* sort equal threat percentages by actual threat to prevent empty rows at the start of combat

## v2.79
* fix long names in the threat list wrapping onto multiple lines instead of truncating

## v2.78
* recognize the assigned Tank role for warning tank detection on Retail and WoW Forever

## v2.77
* fix a Righteous Fury aura lookup error in battlegrounds on WoW Forever

## v2.76
* implemented a TPS fallback if targetGUIDs are secret

## v2.75
* update libs
* use FileDataID format to register sound files

## v2.74
* use WOW_PROJECT_CAMELOT to identify WoW Forever

## v2.73
* add support for WoW Forever and Retail (mainline)
  * target filter list matches boss encounter names on mainline
  * target of target (healer) mode is disabled on mainline
  * tank detection uses spec role on Retail and stances/forms/Righteous Fury on Forever
* add tank mode warnings: warns while you have aggro if another player gets close to you
* add option for minimum time between warnings
* add repeated warnings option
* add spec/dual spec profiles (LibDualSpec)
* improved test mode: simulates a fight with class colors
* fix errors when switching to an older, not yet migrated profile
* target name in the header is now clipped at the frame edge
* add threat per second display option and time to pull aggro option

## v2.72
* fix new aura lookup error (thanks @ngrudnitsky)
* update toc for tbc and classic era

## v2.71
* fix filter bug when having old outOfMelee enabled in config
* improve pullaggrobar percentage display
* bump MOP toc

## v2.70
* improve pull aggro bar behavior
* add options to display percentage points rather than relative threat required

## v2.69
* fix logic error in ignite indicator update
* add filter menu that currently supports filtering out of melee range
* add off tank colors (off tanks are group/raid members marked as maintanks or that have the role tank, but are currently not tanking)
* add pull aggro bar option
