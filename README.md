# Willowdale Mudlet Mapper

A custom GMCP mapper for WillowdaleMUD, providing automatic room mapping and navigation features for the Mudlet client.

## Features

- Automatic room mapping using GMCP data
- Coordinate-based room positioning with exitsv2 support
- Speedwalking and pathfinding
- Room tags, with map symbols, to walk back to places you name
- Terrain-aware routing, and the mapper's own right-click menu and map overlay
- Crowdmap support (future implementation)

## Installation

1. Download the latest WillowdaleMudletMapper.mpackage from the releases
2. Open Mudlet and connect to WillowdalemMUD
3. Install the package via Package Manager

## Usage

Common commands:
- `mapper` - List every command the mapper has
- `mapper goto <room ID>` - Walk to a specific room
- `mapper goto <area name>` - Walk to an area, or `mapper goto <tag>` for the nearest room with a tag
- `mapper find <name>` - Find rooms by name, to get the ID to walk to
- `mapper path <room ID>` - Show the directions there and highlight the path, without walking it (`showpath` for short)
- `mapper stop` - Stop walking (`mstop` for short)
- `mapper tag <name> [room]` / `mapper untag <name> [room]` - Put a tag on a room, or take it off
- `mapper tags [name]` - List the tags, or the rooms carrying one
- `mapper terrain [biome weight]` - List what each kind of ground costs a walk, or make one cost more so walks go round it
- `mapper config safewalk on` - Keep walks on roads, paths, inns and post offices, the ground the game marks safe from hostile mobs
- `mapper config` - View or change mapper settings (`mconfig` for short)
- `mapper config autoupdate off` - Be asked before each update installs, instead of updates installing on their own
- `mapper check` - Look for an update now rather than at the next connect
- `mapper on` / `mapper off` - Turn the creation of new rooms on and off

Right-clicking a room on the map opens a "Willowdale mapper" submenu with Walk
here, Show path here (Clear path while one is shown), Look at room, Lock/Unlock
this area and Tag this room,
which applies the tag you named last. The map also draws a line of information
about the room you are standing in; turn it off in the map's own Info menu.

Updates install on their own a few seconds after you connect, never in the
middle of a walk, followed by one line naming the old version and the new.
An update that needs you to do something before or after installing it is
shown with its notes and a link instead, as is every update with `autoupdate`
off.

## Development

This project uses Muddler for building. To build:
```bash
muddler
```

### Local CI profiles

Muddler's local CI helper reinstalls the package on every build, and each
uninstall would normally restore Mudlet's `generic_mapper` package - a download
that then races the reinstall. The uninstall handler skips that restore when it
sees the helper's own `Muddler` global, so a profile running local CI needs no
setup. A profile that rebuilds some other way can opt out explicitly by setting
the global `_willowdale_mapper_devmode` to `true` before the uninstall, for
instance from the helper's `preremove` hook.

A real uninstall in a profile with neither still restores `generic_mapper` as
before.

The same two globals keep updates from installing on their own in such a
profile, so a local build is not replaced by the released package: the update
is offered instead, with its notes and a link.

## Credits

Originally forked from the IRE Mudlet Mapper project and adapted specifically for WillowdaleMUD.
