-- Auto-updater for mapper script
--
-- An update installs on its own. The feed is fetched a few seconds after login,
-- or by `mapper check`, and a newer version is downloaded and installed without
-- asking, which ends in the one "Updated X -> Y." line from load_settings.lua.
-- The player gets the prompt instead - the notes, a link and `mapper update`,
-- as for every update before - when any release they have not got yet carries
-- an action: something they have to do before or after installing it, from an
-- "Action needed:" line in that release's changelog section. Every one of
-- those releases is looked at, not only the newest, so a player whose update
-- skips a release that needs something still hears of it. The prompt is also
-- what a player gets with the autoupdate setting off, in a dev profile, and
-- when the last silent install of the same version did not take.
--
-- One silent attempt per version. The version is written to a file in the
-- download folder before its download starts. When a later check finds that
-- version still the newest and still not installed, the attempt failed - the
-- download or the install went wrong, or the package on the server is older
-- than the feed - and the player gets the prompt rather than the package being
-- downloaded again on every connect. A file, because the record has to outlive
-- the reinstall and a restart, and the settings file is the player's.
--
-- Never in the middle of a walk: the reinstall rebuilds the mapper table, which
-- does not carry the walk's path and counter across, so a silent install that
-- arrives during a walk waits for it to end. An update the player asked for
-- installs at once, as it always has.

local downloadfolder = getMudletHomeDir() .. "/map downloads/"
-- The version the last silent install went for
local attemptfile = downloadfolder .. "mapper_update_attempt.txt"

--------------------------------------------------------------------------------
-- Version Comparison
--------------------------------------------------------------------------------

-- Compare semantic versions: returns true if v1 > v2
function mapper.compare_versions(v1, v2)
	local function split(v)
		local t = {}
		for num in string.gmatch(tostring(v), "%d+") do
			table.insert(t, tonumber(num))
		end
		return t
	end

	local version1 = split(v1)
	local version2 = split(v2)

	for i = 1, math.max(#version1, #version2) do
		local part1 = version1[i] or 0
		local part2 = version2[i] or 0
		if part1 > part2 then return true end
		if part1 < part2 then return false end
	end
	return false
end

--------------------------------------------------------------------------------
-- Update Check Triggers
--------------------------------------------------------------------------------

function mapper.checkupdatestart(...)
	if mapper.checkforupdatetimer then
		killTimer(mapper.checkforupdatetimer)
	end
	-- Check for mapper script updates after a short random delay
	-- Silent by default - only show messages if an update is available
	mapper.updateCheckVerbose = false
	mapper.checkforupdatetimer = tempTimer(math.random(3, 10), function()
		mapper.checkforupdate()
	end)
end

-- Verbose update check (manual trigger)
function mapper.checkupdateverbose()
	mapper.updateCheckVerbose = true
	mapper.checkforupdate()
end

--------------------------------------------------------------------------------
-- Update Check Functions
--------------------------------------------------------------------------------

-- Check for mapper script updates
-- Called automatically on login via "mapper logged in" event
function mapper.checkforupdate()
	if mapper.checkingupdates then
		return
	end

	-- Ensure download folder exists
	if not lfs.attributes(downloadfolder) then
		if lfs and lfs.mkdir then
			local t, s = lfs.mkdir(downloadfolder)
			if not t and s ~= "File exists" then
				mapper.notify("Couldn't make the '" .. downloadfolder .. "' folder; " .. s)
				return
			end
		else
			mapper.notify(
				"Sorry, but you need LuaFileSystem (lfs) installed, or have the '"
				.. downloadfolder
				.. "' folder exist."
			)
			return
		end
	end

	-- Download releases.json to check for updates
	mapper.releasesfile = downloadfolder .. "releases.json"
	mapper.checkingupdates = true
	if mapper.updateCheckVerbose then
		mapper.echo("Checking for mapper updates...")
	end
	downloadFile(mapper.releasesfile, "https://updates.willowdalemud.com/static/resources/mapper/releases.json")
end

-- Download the latest mapper package. `silent` is a silent install's
-- { version, verbose }: the download is not announced, and the install waits
-- for a walk to end. Without it - a click on the link, or `mapper update` -
-- the download is announced and installs the moment it arrives, taking over
-- from a silent one that is still downloading or waiting.
function mapper.downloadmapperscript(silent)
	mapper.silentupdate = silent
	local say = silent and mapper.notify or mapper.echo
	local file = getModulePath("WillowdaleMudletMapper") or
		getMudletHomeDir() .. "/map downloads/WillowdaleMudletMapper.mpackage"
	if io.exists(file) then
		local s, m = os.remove(file)
		if not s then
			say(string.format(
				"Couldn't delete the old package (located at %s), because of: %s. This might be a problem.", file, m))
		end
	end
	mapper.downloadedscript = file
	downloadFile(
		mapper.downloadedscript,
		"https://updates.willowdalemud.com/static/resources/mapper/WillowdaleMudletMapper.mpackage"
	)
	if not silent then
		mapper.echo("Downloading mapper update...")
	end
end

-- Install the downloaded mapper package
function mapper.installMapperScript()
	-- Write the settings out before the package goes away, so an update keeps
	-- whatever the player changed this session
	if mapper.saveoptions then
		mapper.saveoptions()
	end
	local path = getModulePath("WillowdaleMudletMapper")
	if not path then
		-- Set flag so handleUninstall knows this is an update, not a real uninstall
		mapper.isUpdating = true
		uninstallPackage("WillowdaleMudletMapper")
		tempTimer(1, [[installPackage(mapper.downloadedscript)]])
	else
		reloadModule("WillowdaleMudletMapper")
	end
end

-- A walk has ended, whichever way it did. A silent install whose package
-- arrived during it goes in now - from a timer, so that the package is not
-- taken away inside the room arrival that ended the walk.
function mapper.installheldupdate()
	local silent = mapper.silentupdate
	if not (silent and silent.held) or mapper.autowalking then
		return
	end
	tempTimer(0, function()
		-- Taken over by an update the player asked for, or a new walk has
		-- started, which this then waits for in turn
		if mapper.silentupdate ~= silent or mapper.autowalking then
			return
		end
		mapper.silentupdate = nil
		mapper.installMapperScript()
	end)
end

--------------------------------------------------------------------------------
-- Silent Installs
--------------------------------------------------------------------------------

-- What a release needs the player to do, or nil when it needs nothing. A
-- version that predates the marker has no action field at all.
local function actionof(release)
	local action = release.action
	if type(action) == "string" and action:find("%S") then
		return action
	end
	return nil
end

-- A profile that installs its own builds, which the released package is not to
-- replace. The same test as in generic_mapper_handler.lua: Muddler is the local
-- CI helper's own global, and _willowdale_mapper_devmode the explicit opt-out.
local function devprofile()
	return (_willowdale_mapper_devmode or Muddler) and true or false
end

-- The version the last silent install went for, or nil
local function attemptedversion()
	local f = io.open(attemptfile, "r")
	if not f then
		return nil
	end
	local version = f:read("*l")
	f:close()
	return version and version:match("^%s*(.-)%s*$")
end

-- Puts a version on record; true when that worked. Without the record a failed
-- install would be downloaded again on every connect, so a version that cannot
-- be recorded is not installed silently at all.
local function recordattempt(version)
	local f = io.open(attemptfile, "w")
	if not f then
		return false
	end
	f:write(tostring(version) .. "\n")
	f:close()
	return true
end

-- Text in the colour an action is shown in. Every word carries the colour: a
-- notify block is folded at spaces, and each folded line starts out white.
local function standout(text)
	return (text:gsub("(%S+)", "<orange_red>%1")) .. "<reset>"
end

-- The update offered rather than installed: every release the player has not
-- got yet, newest first and each under its own heading, so an update that
-- skips versions still says what changed in the ones it skipped, instead of
-- running their notes together into one list that looks like a single
-- release. `failed` says the silent install of this version did not take.
local function offerupdate(latest, missing, needsaction, failed)
	echo("\n")

	local block = {
		"Update available: <orange>"
		.. tostring(mapper.version)
		.. "<reset> -> <green>"
		.. tostring(latest.version)
		.. "<reset>",
	}
	if failed then
		block[#block + 1] = "The automatic update to " .. tostring(latest.version) .. " did not complete."
	end
	if needsaction then
		block[#block + 1] = standout("This update needs something from you before or after it installs - see Action needed below.")
	end
	for _, release in ipairs(missing) do
		block[#block + 1] = ""
		block[#block + 1] = "<white>"
			.. release.version
			.. (release.released and (" <reset><dim_grey>- " .. release.released) or "")
			.. "<reset>"
		local action = actionof(release)
		if action then
			block[#block + 1] = "  " .. standout("Action needed: " .. action)
		end
		for _, change in ipairs(release.changes or {}) do
			block[#block + 1] = "  - " .. change
		end
	end
	block[#block + 1] = ""
	mapper.notify(block)

	-- The same link and typed command as the Willowdale UI's update offer:
	-- green underlined words, then the command in yellow on the same line, so
	-- a player who has seen one offer knows the other. The underline is
	-- permanent, not on hover: Mudlet styles hover only on OSC 8 links from the
	-- game, and a click on one of those can only send text to the server.
	mapper.notifyIndent()
	cechoLink(
		"<ForestGreen><u>Click here to install the update</u><reset>",
		"mapper.downloadmapperscript()",
		"Download and install version " .. latest.version,
		true
	)
	cecho("<reset>  or type <yellow>mapper update<reset>\n")
end

-- The feed has arrived: install the update, offer it, or say there is none.
local function readfeed(filename)
	mapper.checkingupdates = false
	local verbose = mapper.updateCheckVerbose
	mapper.updateCheckVerbose = false

	local f = io.open(filename)
	if not f then
		return
	end
	local content = f:read("*a")
	io.close(f)

	-- Parse JSON
	local ok, releases = pcall(yajl.to_value, content)
	if not ok or not releases or #releases == 0 then
		mapper.notify("Failed to parse releases.json")
		return
	end

	local latest = releases[1]
	if not latest or not latest.version then
		mapper.notify("Invalid releases.json format")
		return
	end

	-- Compare versions (check if latest is newer than current)
	if not mapper.compare_versions(latest.version, mapper.version) then
		if verbose then
			mapper.echo("You're running the latest version (" .. mapper.version .. ").")
		end
		return
	end

	-- Update available
	mapper.newmapperversion = latest.version

	local missing, needsaction = {}, false
	for _, release in ipairs(releases) do
		if release.version and mapper.compare_versions(release.version, mapper.version) then
			missing[#missing + 1] = release
			if actionof(release) then
				needsaction = true
			end
		end
	end

	-- This version is already downloading, or waiting for a walk to end. That
	-- is not a failed attempt, and it needs no second download.
	local silent = mapper.silentupdate
	if silent and silent.version == latest.version then
		if verbose then
			mapper.echo("Version " .. latest.version .. (silent.held
				and " is downloaded and installs when the walk ends."
				or " is downloading and installs once it has arrived."))
		end
		return
	end

	-- Settings that have not been read back from the file yet are the defaults,
	-- not necessarily the player's
	local failed = false
	if not needsaction and mapper.optionsloaded and mapper.settings.autoupdate and not devprofile() then
		failed = attemptedversion() == latest.version
		if not failed and recordattempt(latest.version) then
			mapper.downloadmapperscript({ version = latest.version, verbose = verbose })
			return
		end
	end

	offerupdate(latest, missing, needsaction, failed)
end

--------------------------------------------------------------------------------
-- Download Handlers
--------------------------------------------------------------------------------

function mapper.downloadedfile(_, filename)
	if not io.exists(filename) then
		return
	end

	-- Handle releases.json for mapper script updates
	if filename == tostring(mapper.releasesfile) then
		readfeed(filename)

		-- Handle downloaded mapper package
	elseif filename == tostring(mapper.downloadedscript) then
		mapper.checkingupdates = false
		local silent = mapper.silentupdate
		if silent and mapper.autowalking then
			-- Installed by mapper.installheldupdate once the walk ends
			silent.held = true
			return
		end
		mapper.silentupdate = nil
		mapper.installMapperScript()
	end
end

--------------------------------------------------------------------------------
-- Error Handlers
--------------------------------------------------------------------------------

-- Mudlet raises sysDownloadError with the error message first, then the local
-- file the download was going to
function mapper.seedownloaderrors(_, errorMessage, filename)
	-- Only handle mapper-related downloads, ignore everything else
	if not filename then return end

	-- Handle releases.json check errors - silent unless verbose
	if filename == mapper.releasesfile then
		mapper.checkingupdates = false
		if mapper.updateCheckVerbose then
			mapper.echo("Could not check for updates (server unavailable).")
			mapper.updateCheckVerbose = false
		end
		return
	end

	-- Handle mapper package download errors. A silent install fails as quietly
	-- as it runs unless the player asked for the check; the attempt is on
	-- record, so at the next check the update is offered instead.
	if filename == mapper.downloadedscript then
		local silent = mapper.silentupdate
		mapper.silentupdate = nil
		if silent and not silent.verbose then
			return
		end
		mapper.notify("Failed to download the update: " .. tostring(errorMessage or "Unknown error"))
		return
	end

	-- Handle generic_mapper restore errors
	if filename == _generic_mapper_restore_path then
		cecho("\n<yellow>[Mapper]<reset> Failed to restore generic_mapper: " ..
			tostring(errorMessage or "Unknown error") .. "\n")
		return
	end

	-- Ignore all other download errors (not our business)
end
