-- Aurora for Luanti
-- Draws a continuous, billowing curtain of light across the northern sky
-- on cold nights.
--
-- Principle: the curtain consists of a fixed grid of tall light strips standing
-- close together. Every grid slot is refilled every 1.6 s, and every strip
-- lives for up to 8 s: so five generations overlap per slot and a single
-- strip is barely noticeable.
-- The strips follow the motion of the curtain shape (velocity and
-- acceleration); the curtain itself is anchored in the world and only glides
-- after the player when they move far away.
--
-- License: MIT

local modname = core.get_current_modname()
local storage = core.get_mod_storage()
local settings = core.settings

---------------------------------------------------------------------------
-- Settings (see settingtypes.txt)
---------------------------------------------------------------------------
local CHANCE    = tonumber(settings:get("aurora_chance")) or 0.6
local ONLY_COLD = settings:get_bool("aurora_only_cold", true)
local HEAT_MAX  = tonumber(settings:get("aurora_heat_max")) or 35
local DENSITY   = tonumber(settings:get("aurora_density")) or 1.0
local DIST      = tonumber(settings:get("aurora_distance")) or 55
local HEIGHT    = tonumber(settings:get("aurora_height")) or 30
local CURTAIN_H = tonumber(settings:get("aurora_curtain_height")) or 34
local BRIGHT    = tonumber(settings:get("aurora_brightness")) or 1.0
local ADDITIVE  = settings:get_bool("aurora_additive", false)
local COLOR_VAR = tonumber(settings:get("aurora_color_variation")) or 1.0

local HALF_WIDTH = 80                          -- half width of the band
local RESPAWN    = 1.2                         -- each slot refilled every 1.2 s
local LIFE_MAX   = 8                           -- lifetime at rest
local LIFE_MIN   = 2 * RESPAWN                 -- lifetime during fast movement

-- Anchoring: inside this zone the curtain stays fixed in the sky
local ZONE_Y     = 14                          -- nodes up/down
local ZONE_Z     = 20                          -- nodes north/south
local FOLLOW_MAX = 8                           -- max. follow speed
local FOLLOW_TAU = 1.5                         -- smoothing of the following (s)
local SNAP_DIST  = 160                         -- farther away: reposition immediately

-- Grid spacing: must be smaller than the strip width (σ ≈ 0.085·H)
local SIGMA      = 0.06 * CURTAIN_H
local SPACING    = math.max(1.2, math.min(6, 2.0 / DENSITY))
-- Normalisation so that overlapping strips add up to ≈ 1
local OVERLAP    = SPACING / (math.sqrt(2 * math.pi) * SIGMA)

-- Mode: "auto" (night + chance + cold), "on" (always), "off" (never)
local mode = storage:get_string("mode")
if mode ~= "on" and mode ~= "off" then mode = "auto" end

local world_seed = (tonumber(core.get_mapgen_setting("seed")) or 0) % 1000003

---------------------------------------------------------------------------
-- Helper functions
---------------------------------------------------------------------------
local sin, sqrt, floor, random = math.sin, math.sqrt, math.floor, math.random
local function clamp(v, a, b) return math.max(a, math.min(b, v)) end
local function smooth(e0, e1, x)
	local t = clamp((x - e0) / (e1 - e0), 0, 1)
	return t * t * (3 - 2 * t)
end

local function night_factor(tod)
	if tod >= 0.85 or tod <= 0.15 then return 1 end
	if tod > 0.80 then return (tod - 0.80) / 0.05 end
	if tod < 0.20 then return (0.20 - tod) / 0.05 end
	return 0
end

local function night_id(tod)
	local d = core.get_day_count()
	if tod < 0.5 then d = d - 1 end
	return d
end

local night_cache = {id = nil, active = false, phase = 0, red = false,
	main_base = 1, saum_base = 1}
local function night_info(tod)
	local id = night_id(tod)
	if night_cache.id ~= id then
		local rng = PcgRandom(world_seed * 7919 + id)
		night_cache.id = id
		night_cache.active = rng:next(0, 9999) / 10000 < CHANCE
		night_cache.phase = rng:next(0, 6283) / 1000
		night_cache.red = rng:next(0, 99) < 25
		-- Base colour of the night: mostly classic green, sometimes turquoise or yellow-green
		local m = rng:next(0, 99)
		night_cache.main_base = m < 60 and 1 or (m < 85 and 1.9 or 0.3)
		-- Fringe: mostly violet, red/pink on red nights, otherwise occasionally blue
		local sb = rng:next(0, 99)
		night_cache.saum_base = night_cache.red and 2.6
			or (sb < 70 and 1 or (sb < 85 and 0.2 or 1.8))
	end
	return night_cache
end

local function activity(t, ph)
	local a = 0.6 + 0.28 * sin(t * 0.021 + ph) + 0.18 * sin(t * 0.057 + ph * 1.7)
	return clamp(a, 0.15, 1)
end

local get_natural_light = core.get_natural_light
local function sees_sky(pos)
	if pos.y < -30 then return false end
	local light = get_natural_light and get_natural_light(pos, 0.5)
		or core.get_node_light(pos, 0.5)
	return light ~= nil and light >= 15
end

local function is_cold(pos)
	if not ONLY_COLD then return true end
	local bd = core.get_biome_data and core.get_biome_data(pos)
	if not bd or not bd.heat then return true end
	return bd.heat <= HEAT_MAX
end

---------------------------------------------------------------------------
-- Shape of the curtain (everything in world x coordinates, so that the curtain
-- stays in place when you walk sideways)
---------------------------------------------------------------------------
-- Northward offset of the curtain line
local function curve_z(x, t, ph)
	return 16 * sin(x * 0.031 + t * 0.045 + ph)
		+ 7 * sin(x * 0.083 - t * 0.11 + ph * 2.3)
		+ 2.5 * sin(x * 0.21 + t * 0.12 + ph * 0.7)
end

-- Height of the lower edge
local function curve_y(x, t, ph)
	return 4 * sin(x * 0.019 + t * 0.03 + ph) + 1.8 * sin(x * 0.07 - t * 0.09)
end

-- Pattern of rays and patches along the band
local function rays(x, t, ph)
	local fine = 0.5 + 0.5 * sin(x * 0.61 + t * 0.12 + ph)
	local mid  = 0.5 + 0.5 * sin(x * 0.23 - t * 0.07 + ph * 2)
	local slow = 0.5 + 0.5 * sin(x * 0.071 + t * 0.06 + ph * 0.5)
	return 0.3 + 0.7 * (0.6 * fine * mid + 0.4 * slow)
end

local function patches(x, t, ph)
	local p = 0.5 + 0.5 * sin(x * 0.017 + t * 0.025 + ph * 3)
	return 0.35 + 0.65 * p ^ 1.4
end

-- Colour gradient along the band that shifts slowly
local function main_color(x, t, info)
	return info.main_base + COLOR_VAR * (0.55 * sin(x * 0.013 + t * 0.008 + info.phase)
		+ 0.3 * sin(x * 0.041 - t * 0.017 + info.phase * 2))
end
local function saum_color(x, t, info)
	return info.saum_base + COLOR_VAR * (0.6 * sin(x * 0.017 - t * 0.011 + info.phase * 3)
		+ 0.25 * sin(x * 0.052 + t * 0.02))
end

-- Folds: where the curtain runs towards the viewer, it appears brighter
local function fold(x, t, ph)
	local dz = (curve_z(x + 0.5, t, ph) - curve_z(x - 0.5, t, ph))
	return clamp(sqrt(1 + dz * dz * 1.5), 1, 2.2)
end

---------------------------------------------------------------------------
-- Particles
---------------------------------------------------------------------------
-- The brightness is built directly into the texture (^[opacity, in steps, so that
-- the client can cache the variants). alpha_tween now only handles
-- the soft fading in and out. This way the brightness stays correct even if
-- a Luanti version ignores alpha_tween for single particles.
-- The default is normal alpha blending: overlaps can never get brighter than
-- the texture colour, so the curtain stays colourful instead of white.
-- Deliberately without alpha_tween, as it does not behave the same in all versions.
local LEVELS = 48
-- Colour palettes (textures are neutral and light, and get tinted)
local MAIN_PAL = {             -- 0 yellow-green, 1 green, 2 turquoise, 3 cyan
	{150, 240, 85}, {55, 235, 115}, {45, 220, 175}, {70, 195, 235},
}
local SAUM_PAL = {             -- 0 blue, 1 violet, 2 pink, 3 red
	{80, 110, 235}, {150, 70, 215}, {225, 80, 175}, {225, 55, 85},
}
local COLOR_STEPS = 5          -- intermediate steps per colour pair
local tint_cache = {}
local function tint(pal, p)
	p = clamp(p, 0, #pal - 1)
	local q = floor(p * COLOR_STEPS + 0.5) / COLOR_STEPS
	local key = tostring(pal) .. q
	local hex = tint_cache[key]
	if not hex then
		local i = floor(q)
		local f = q - i
		local c1, c2 = pal[i + 1], pal[math.min(#pal, i + 2)]
		hex = ("#%02x%02x%02x"):format(
			floor(c1[1] + (c2[1] - c1[1]) * f + 0.5),
			floor(c1[2] + (c2[2] - c1[2]) * f + 0.5),
			floor(c1[3] + (c2[3] - c1[3]) * f + 0.5))
		tint_cache[key] = hex
	end
	return hex
end

-- life determines how many generations overlap
local function tex(name, alpha, hex, life)
	local gens = math.max(1, life / RESPAWN)
	local a
	if ADDITIVE then
		a = clamp(alpha * 2 / gens * OVERLAP * 1.6, 0, 1)
	else
		-- target coverage -> coverage per single strip
		local n_eff = math.max(1, gens / OVERLAP)
		a = 1 - (1 - clamp(alpha, 0, 0.92)) ^ (1 / n_eff)
	end
	if a < 0.004 then return nil end
	local lvl = math.max(1, floor(a * LEVELS + 0.5))
	if hex then name = name .. "^[multiply:" .. hex end
	return {
		name = name .. "^[opacity:" .. floor(lvl / LEVELS * 255),
		blend = ADDITIVE and "add" or "alpha",
	}
end

local ZERO = {x = 0, y = 0, z = 0}
local function particle(pname, pos, size, life, texname, alpha, vel, hex, acc)
	local texture = tex(texname, alpha, hex, life)
	if not texture then return end
	core.add_particle({
		pos = pos,
		velocity = vel or ZERO,
		acceleration = acc or ZERO,
		expirationtime = life,
		size = size * 10,             -- 10 units = 1 node
		texture = texture,
		vertical = true,
		glow = 14,
		collisiondetection = false,
		playername = pname,
	})
end


---------------------------------------------------------------------------
-- Anchoring per player
-- The curtain hangs from an anchor point (height and north-south position). As
-- long as the player stays in the zone around the anchor, the curtain stands
-- still in the sky – jumping, climbing or hills change nothing. If the player
-- leaves the zone, the anchor glides after them. All strips receive the anchor
-- velocity so that they stay together while following.
---------------------------------------------------------------------------
local anchors = {}

local function follow_speed(d, zone)
	local over = math.abs(d) - zone
	if over <= 0 then return 0 end
	local v = math.min(FOLLOW_MAX, over * 0.6)
	return d > 0 and v or -v
end

local function update_anchor(name, eye, dt)
	local a = anchors[name]
	if not a or math.abs(eye.y - a.y) > SNAP_DIST
			or math.abs(eye.z - a.z) > SNAP_DIST then
		a = {y = eye.y, z = eye.z, vy = 0, vz = 0}
		anchors[name] = a
		return a
	end
	local k = math.min(1, dt / FOLLOW_TAU)
	a.vy = a.vy + (follow_speed(eye.y - a.y, ZONE_Y) - a.vy) * k
	a.vz = a.vz + (follow_speed(eye.z - a.z, ZONE_Z) - a.vz) * k
	a.y = a.y + a.vy * dt
	a.z = a.z + a.vz * dt
	return a
end

core.register_on_leaveplayer(function(player)
	anchors[player:get_player_name()] = nil
end)

-- Velocity and acceleration of a curve at time t
local function motion(f, x, t, ph)
	local a, b, c = f(x, t - 1, ph), f(x, t, ph), f(x, t + 1, ph)
	return (c - a) / 2, (c - 2 * b + a), b
end

local function spawn_for_player(player, t, t_prev, info, strength, dt)
	local ppos = player:get_pos()
	if not ppos then return end
	local eye = vector.offset(ppos, 0, 1.5, 0)
	local pname = player:get_player_name()
	local anc = update_anchor(pname, eye, dt)
	if not sees_sky(vector.round(eye)) then return end
	if mode == "auto" and not is_cold(ppos) then return end

	local ph = info.phase
	local base = 1.7 * strength * BRIGHT

	-- Lifetime: long at rest (very soft), short as soon as movement is foreseeable.
	-- Strips created before the following started then disappear quickly
	-- instead of remaining as offset copies.
	local speed = math.sqrt(anc.vy * anc.vy + anc.vz * anc.vz)
	local pv = player.get_velocity and player:get_velocity() or ZERO
	local edge_y = math.abs(eye.y - anc.y) / ZONE_Y
	local edge_z = math.abs(eye.z - anc.z) / ZONE_Z
	local moving = math.max(
		smooth(0.35, 0.85, math.max(edge_y, edge_z)),   -- close to the zone edge
		clamp(speed / 2, 0, 1),                         -- anchor is following
		clamp((math.abs(pv.y) + math.abs(pv.z) * 0.5 - 1) / 4, 0, 1)) -- player is moving
	local life = LIFE_MAX + (LIFE_MIN - LIFE_MAX) * moving

	-- grid slots in the visible area (anchored in world x)
	local j0 = math.ceil((eye.x - HALF_WIDTH) / SPACING)
	local j1 = floor((eye.x + HALF_WIDTH) / SPACING)

	for j = j0, j1 do
		-- each slot is refilled every RESPAWN seconds, staggered in time
		-- (time-based, so it looks the same at any server tick rate)
		local off = (j * 0.6180339887) % 1 * RESPAWN
		if floor((t + off) / RESPAWN) ~= floor((t_prev + off) / RESPAWN) then
			local x = j * SPACING
			local dx = x - eye.x
			-- soft ends of the band
			local edge = smooth(HALF_WIDTH, HALF_WIDTH * 0.6, math.abs(dx))
			local r = rays(x, t, ph)
			local a = base * edge * (0.4 + 0.6 * r)
				* (0.5 + 0.5 * patches(x, t, ph)) * fold(x, t, ph) / 1.3
			if a > 0.01 then
				local vz, az, cz = motion(curve_z, x, t, ph)
				local vy, ay, cy = motion(curve_y, x, t, ph)
				local z = anc.z + DIST + cz
				local y0 = anc.y + HEIGHT + cy
				-- motion of the curtain shape + following of the anchor
				local vel = {x = 0, y = vy + anc.vy, z = vz + anc.vz}
				local acc = {x = 0, y = ay, z = az}
				-- restless upper edge: strip height follows the rays
				local h = CURTAIN_H * (0.8 + 0.35 * r)
				particle(pname, {x = x, y = y0 + h / 2, z = z}, h, life,
					"aurora_vorhang.png", a, vel,
					tint(MAIN_PAL, main_color(x, t, info)), acc)

				-- second, more distant and fainter band during strong phases
				if strength > 0.45 and j % 2 == 1 then
					local x2 = x + 37
					local r2 = rays(x2, t, ph + 1)
					local a2 = a * 0.45 * smooth(0.45, 0.8, strength) * r2 / r
					local vz2, az2, cz2 = motion(curve_z, x2, t * 0.8, ph + 2)
					local z2 = anc.z + DIST + 40 + cz2
					local h2 = CURTAIN_H * (0.85 + 0.3 * r2)
					particle(pname, {x = x, y = y0 + 28 + h2 / 2, z = z2}, h2 * 1.1,
						life, "aurora_vorhang.png", a2,
						{x = 0, y = vel.y, z = vz2 * 0.8 + anc.vz},
						tint(MAIN_PAL, main_color(x2, t, info) + 0.3),
						{x = 0, y = ay, z = az2 * 0.64})
				end

				-- fringe at the top (violet, pink, red or blue), half as dense
				if j % 2 == 0 then
					local hs = CURTAIN_H * 1.15
					particle(pname, {x = x, y = y0 + h * 0.4 + hs / 2, z = z + 1},
						hs, life, "aurora_saum.png", a * 1.3, vel,
						tint(SAUM_PAL, saum_color(x, t, info)), acc)
				end
			end
		end
	end

	-- fine rays for the flickering
	if random() < 4 * dt then
		local n = floor(1.5 * strength * DENSITY + random())
		for _ = 1, n do
			local x = eye.x + (random() * 2 - 1) * HALF_WIDTH * 0.85
			local r = rays(x, t, ph)
			if random() < r then
				local vz, az, cz = motion(curve_z, x, t, ph)
				local vy, ay, cy = motion(curve_y, x, t, ph)
				local z = anc.z + DIST + cz - 0.5
				local y0 = anc.y + HEIGHT + cy
				local h = CURTAIN_H * (0.5 + 0.5 * random())
				particle(pname, {x = x, y = y0 + h / 2, z = z}, h,
					math.min(life, 3 + random() * 2),
					"aurora_strahl.png",
					0.3 * strength * BRIGHT * patches(x, t, ph),
					{x = 0, y = vy + anc.vy, z = vz + anc.vz}, nil,
					{x = 0, y = ay, z = az})
			end
		end
	end
end

---------------------------------------------------------------------------
-- Main loop
-- Own stepless clock: core.get_gametime() only counts whole seconds,
-- which would make the curtain shape stutter.
---------------------------------------------------------------------------
local clock = nil
core.register_globalstep(function(dtime)
	-- on every server step (approx. 0.05–0.1 s): finest possible gradation
	local dt = math.min(dtime, 0.5)
	local t_prev = clock or (core.get_gametime() or 0)
	clock = t_prev + dt
	if mode == "off" then return end

	local tod = core.get_timeofday()
	local t = clock
	local info = night_info(tod)
	local strength

	if mode == "on" then
		strength = activity(t, info.phase)
	else
		local nf = night_factor(tod)
		if nf <= 0 or not info.active then return end
		strength = nf * activity(t, info.phase)
	end
	if strength < 0.05 then return end

	for _, player in ipairs(core.get_connected_players()) do
		spawn_for_player(player, t, t_prev, info, strength, dt)
	end
end)

---------------------------------------------------------------------------
-- Chat command
---------------------------------------------------------------------------
core.register_chatcommand("aurora", {
	params = "[on | off | auto]",
	description = "Turn aurora on/off or show status",
	func = function(name, param)
		param = param:trim():lower()
		if param == "" or param == "status" then
			local info = night_info(core.get_timeofday())
			return true, ("Mode: %s – Aurora tonight: %s"):format(
				mode, info.active and "yes" or "no")
		end
		if param ~= "on" and param ~= "off" and param ~= "auto" then
			return false, "Usage: /aurora [on | off | auto]"
		end
		if not core.check_player_privs(name, {server = true}) then
			return false, "You need the 'server' privilege for this."
		end
		mode = param
		storage:set_string("mode", mode)
		return true, "Aurora mode: " .. mode
	end,
})

core.log("action", "[" .. modname .. "] loaded")
