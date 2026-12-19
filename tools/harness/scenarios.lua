-- Test scenarios for harness.lua. Each one runs the real AI for ~30 s of game time.
--   homuntype  homunculus S type (EIRA=48, BAYERI=49, SERA=50, DIETER=51, ELEANOR=52)
--   merc       { mertype = N } run AI_M.lua instead of AI.lua for a mercenary (21 = SWORDMAN01)
--   skills     skills the homunculus has learned
--   mobs       monster positions (owner stands at 100,100, all monsters attack the owner);
--              { x, y, mobId } behaves like that rAthena monster (fixtures/rathena.lua RA_MOB):
--              aggressive ones attack the owner, passive ones fight back, plants never move
--   private    true to run with ServerType = SERVER_PRIVATE (the simulated server uses rAthena's skill data)
--   privateIds rAthena-style actor IDs without changing ServerType (wrong-config check)
--   passive    monsters stand still and attack nobody
--   selfMonster the client's IsMonster() also returns 1 for our own homunculus
--   sp/spregen homunculus max SP and SP regained per second
--   startTick  client uptime in milliseconds (default 1000)
--   dropTactics monster classes whose H_Tactics.lua row is removed (tests the defaults for unknown monsters)
--   tactics    { [monster class] = { [tactic index] = value } } replaces those entries of the default row
--   probeFiller skill names the simulated client answers with the "not learned" filler (range + 1)
--              even though they are in `skills`, and distrusted (`TrustSkillProbe = -1`): the
--              official-client behavior that used to disable the skill at startup
--   afterLoad  function run after every AI load, to patch the AI's tables or wrap its functions
--   onTick     function(world, now, OWNER, HOMUN) run before every AI() call
--   reloadAt   tick that simulates a map change: the client reloads every AI file
--   afterReload function(skillKnown) run right after that reload
--   retainer   { id, x, y, target, homuntype } the owner's other homunculus/mercenary in the world
--   player     { id, x, y } an actor IsMonster() reports as a player (SKILL_OBJECT_CMD target)
--   npcs       { {id, class, x, y}, ... } visible non-monster NPC marker actors
--   set        config overrides applied on top of fixtures/H_Config.lua
--   expect     skills that must be cast at least once
--   forbid     skills that must never be cast
--   minAttacks minimum normal attacks (default 1)
--   checks     named functions that must return true after the run

local cluster = { {103,100}, {104,101}, {104,99}, {103,102}, {105,100} }
local single = { {103,100} }
-- 40 monsters spread around the owner, for profiling the per-tick cost
local crowd = {}
for i = 0, 39 do crowd[#crowd + 1] = { 100 + (i % 8) * 2 - 7, 100 + math.floor(i / 8) * 3 - 6 } end

local BAYERI_SKILLS = { "MH_STAHL_HORN", "MH_HEILIGE_STANGE", "MH_GOLDENE_FERSE", "MH_ANGRIFFS_MODUS",
	"MH_STEINWAND", "MH_GLANZEN_SPIES", "MH_HEILIGE_PFERD", "MH_GOLDENE_TONE" }
local DIETER_SKILLS = { "MH_MAGMA_FLOW", "MH_GRANITIC_ARMOR", "MH_LAVA_SLIDE", "MH_PYROCLASTIC",
	"MH_VOLCANIC_ASH", "MH_BLAST_FORGE", "MH_TEMPERING" }
-- the same Dieter for a homunculus that never learned Lava Slide
local DIETER_SKILLS_NO_LAVA = { "MH_MAGMA_FLOW", "MH_GRANITIC_ARMOR", "MH_PYROCLASTIC",
	"MH_VOLCANIC_ASH", "MH_BLAST_FORGE", "MH_TEMPERING" }
local SERA_SKILLS = { "MH_SUMMON_LEGION", "MH_NEEDLE_OF_PARALYZE", "MH_POISON_MIST", "MH_PAIN_KILLER",
	"MH_TOXIN_OF_MANDARA", "MH_NEEDLE_STINGER" }
local EIRA_SKILLS = { "MH_LIGHT_OF_REGENE", "MH_OVERED_BOOST", "MH_ERASER_CUTTER", "MH_XENO_SLASHER",
	"MH_SILENT_BREEZE", "MH_TWISTER_CUTTER", "MH_ABSOLUTE_ZEPHYR" }
local ELEANOR_SKILLS = { "MH_STYLE_CHANGE", "MH_SONIC_CLAW", "MH_SILVERVEIN_RUSH", "MH_MIDNIGHT_FRENZY",
	"MH_TINDER_BREAKER", "MH_CBC", "MH_EQC", "MH_BLAZING_AND_FURIOUS", "MH_THE_ONE_FIGHTER_RISES" }

-- Isolated checks of the real learned-level code. Keep the server's actual skill tree unchanged.
local function withSkillRecoveryState(check)
	local names = { "LearnedSkill", "LearnedSkillSaved", "GetLearnedSkillLevel", "GetV",
		"SkillLevelProbing", "TrustSkillProbe", "ServerType", "UseDieterLavaSlide", "LavaSlideMode",
		"SaveLearnedSkillCap", "LEARNED_SKILL_RECHECK_SECONDS",
		"SkillGround", "UpdateTimeoutFile", "AutoSkillCooldown", "AutoSkillTimeout", "AutoSkillCastTimeout",
		"CastSkill", "CastSkillLevel", "CastSkillMode", "CastSkillTime", "CastSkillState", "CastSkillSP",
		"CastSkillEnemy", "ComboFollowAt", "ComboSCTimeout", "ComboSVTimeout" }
	local saved = {}
	for _, name in ipairs(names) do saved[name] = _G[name] end
	local realTime = os.time
	local clock = { now = realTime(), saves = 0 }
	os.time = function() return clock.now end
	LearnedSkill, LearnedSkillSaved = {}, {}
	SkillLevelProbing, TrustSkillProbe, ServerType = 1, -1, SERVER_OFFICIAL
	LEARNED_SKILL_RECHECK_SECONDS = 3600
	GetLearnedSkillLevel = function() return 0, true, 10, true end
	SaveLearnedSkillCap = function(skill, cap)
		clock.saves = clock.saves + 1
		LearnedSkillSaved[skill] = { cap, clock.now }
	end
	SkillGround = function() clock.casts = (clock.casts or 0) + 1 end
	UpdateTimeoutFile = function() end
	AutoSkillCooldown, CastSkill = { [MH_LAVA_SLIDE] = 1 }, 0
	local ok, result = pcall(check, clock, saved)
	os.time = realTime
	for _, name in ipairs(names) do _G[name] = saved[name] end
	if not ok then error(result) end
	return result
end

-- SkillList/SkillInfo against the rAthena skill trees (db/re/homunculus_db.yml): same max levels,
-- every active skill listed and per-level SkillInfo entries for every level
local function checkSkillTrees()
	assert(RA_HOMUN and RA_SKILL, "fixtures/rathena.lua missing: run python tools/harness/rathena_sync.py")
	local problems = {}
	local function name(id) return (RA_SKILL[id] and RA_SKILL[id].name) or tostring(id) end
	for const, tree in pairs(RA_HOMUN) do
		local list = SkillList[_G[const]] or {}
		for id, lvl in pairs(list) do
			local ra, si = tree[id], SkillInfo[id]
			if not ra then
				problems[#problems + 1] = const .. ": " .. name(id) .. " is not in the rAthena skill tree"
			elseif ra.maxlv ~= lvl then
				problems[#problems + 1] = ("%s: %s max level %d, rAthena %d"):format(const, name(id), lvl, ra.maxlv)
			end
			if not si then
				problems[#problems + 1] = const .. ": " .. name(id) .. " has no SkillInfo"
			else
				for idx = 2, 9 do
					if type(si[idx]) == "table" and #si[idx] < lvl then
						problems[#problems + 1] = ("%s: SkillInfo[%s][%d] has %d levels, needs %d"):format(
							const, name(id), idx, #si[idx], lvl)
					end
				end
			end
		end
		for id in pairs(tree) do
			if not list[id] and RA_SKILL[id] and RA_SKILL[id].target ~= "Passive" then
				problems[#problems + 1] = const .. ": active skill " .. name(id) .. " missing from SkillList"
			end
		end
	end
	table.sort(problems)
	if #problems > 0 then error(table.concat(problems, "; "), 0) end
	return true
end

-- Damage model (damage.lua). The expected numbers were worked out by hand from the rAthena
-- source (status.cpp, battle.cpp, skills/homunculus/*.cpp) for the level 275 profiles in
-- fixtures/homun_stats.lua against a zero-defense Neutral dummy, independently of the model:
--   Eleanor: batk 1171, ATK 216-407 -> a normal attack deals 1481 (def2 1 comes off the 1482 base)
--   Sonic Claw lv5: ratio 550% -> 8150 per sphere; Eira: MATK 1427 (Min = Max, hom_setting 0x20)
--   Xeno Slasher lv10: ratio 12998% -> 185478; Twister Cutter lv10: ratio 13823% -> 197254
local function damageModelChecks()
	local checks = {}
	local function dummy(over)
		local o = { def = 0, mdef = 0, flee = 0, element = "Neutral", elv = 1 }
		for k, v in pairs(over or {}) do o[k] = v end
		return Damage.mobStatus({ level = 1, vit = 1, int = 0, agi = 1 }, o)
	end
	local eleanor, eira = Damage.homunStatus(HOMUN_PROFILES.ELEANOR), Damage.homunStatus(HOMUN_PROFILES.EIRA)
	checks["homunculus ATK and MATK follow status_calc_homunculus_"] = function()
		assert(eleanor.batk == 1171 and eleanor.atkMin == 216 and eleanor.atkMax == 407, "Eleanor ATK")
		assert(eira.matkMin == 1427 and eira.matkMax == 1427, "Eira MATK")
		assert(Damage.homunStatus(HOMUN_PROFILES.EIRA, { sameMatk = false }).matkMin == 1163, "Min-MATK")
		return true
	end
	checks["a normal attack deals batk plus the mean ATK minus soft DEF"] = function()
		assert(Damage.attack(eleanor, dummy()) == 1481, Damage.attack(eleanor, dummy()))
		return true
	end
	checks["Sonic Claw hits once per sphere"] = function()
		local one = Damage.skill(eleanor, MH_SONIC_CRAW, 5, dummy(), { spheres = 1 })
		assert(one == 8150, one)
		assert(Damage.skill(eleanor, MH_SONIC_CRAW, 5, dummy(), { spheres = 9 }) == 9 * 8150, "9 spheres")
		return true
	end
	checks["magic skills use MATK, the skill ratio and the multi-hit total"] = function()
		local xeno = Damage.skill(eira, MH_XENO_SLASHER, 10, dummy())
		assert(xeno == 185478, xeno)
		local twister = Damage.skill(eira, MH_TWISTER_CUTTER, 10, dummy())
		assert(twister == 197254, twister)
		return true
	end
	checks["Tinder Breaker, CBC and EQC add a flat 2500/4000/6000 per level plus the base level"] = function()
		-- a normal attack (1481 on the dummy) plus 2500*5+275, 4000*5+275 and 6000*5+275 (battle.cpp)
		assert(Damage.skill(eleanor, MH_TINDER_BREAKER, 5, dummy()) == 14256, "Tinder Breaker")
		assert(Damage.skill(eleanor, MH_CBC, 5, dummy()) == 21756, "CBC")
		assert(Damage.skill(eleanor, MH_EQC, 5, dummy()) == 31756, "EQC")
		return true
	end
	checks["skills whose unit only applies a status deal no damage"] = function()
		assert(Damage.unmodelled(MH_POISON_MIST) == nil, "Poison Mist hits every tick with BF_MAGIC")
		assert(Damage.unmodelled(MH_LAVA_SLIDE) == nil, "Lava Slide hits every tick")
		return true
	end
	checks["hard DEF reduces weapon damage, IgnoreDefense and magic skip it"] = function()
		assert(Damage.skill(eleanor, MH_SONIC_CRAW, 5, dummy({ def = 500 }), { spheres = 1 }) == 4074, "DEF 500")
		assert(Damage.skill(eira, MH_XENO_SLASHER, 10, dummy({ def = 500, mdef = 500 })) == 185478, "IgnoreDefense")
		return true
	end
	checks["hit chance is hit - flee, at least 5%"] = function()
		local dodged = Damage.skill(eleanor, MH_SONIC_CRAW, 5, dummy({ flee = 5000 }), { spheres = 1 })
		assert(math.abs(dodged - 8150 * 0.05) < 0.001, dodged)
		return true
	end
	checks["the target's element scales the damage (attr_fix)"] = function()
		local rate = ElementFix[1][6][9] -- Holy against Undead level 1
		assert(rate and rate ~= 100, "ElementFix not loaded")
		local plain = Damage.skill(eleanor, MH_GLANZEN_SPIES, 10, dummy())
		local holy = Damage.skill(eleanor, MH_GLANZEN_SPIES, 10, dummy({ element = "Undead" }))
		assert(math.abs(holy / plain - rate / 100) < 0.001, holy / plain)
		return true
	end
	-- Calibration against the test server's own benchmark (log/azzy-benchmark.csv). Both
	-- sessions had the dummy of azzy_training.txt and the stats of fixtures/homun_stats.lua:
	--   Sonic Claw: 10,308,584 damage in 136 casts = 75,798 per cast; the model gives 8,150 per
	--     sphere, so the average was 9.30 spheres (the AI kept 9-10 of them)
	--   Xeno Slasher: 6,335,220 in 34 casts = 186,330 per cast, 0.46% above the model
	-- Not explained yet: Twister Cutter's 99,077 per cast is exactly half of the model's 197,254
	-- (with the same 0.46% offset), and a later Xeno Slasher session averaged 113,128 per cast.
	checks["the model reproduces the test server's benchmark"] = function()
		local spheres = 75798 / Damage.skill(eleanor, MH_SONIC_CRAW, 5, dummy(), { spheres = 1 })
		assert(spheres >= 9 and spheres <= 10, spheres)
		local xeno = Damage.skill(eira, MH_XENO_SLASHER, 10, dummy())
		assert(math.abs(186330 / xeno - 1) < 0.01, 186330 / xeno)
		return true
	end
	return checks
end

-- plants never get skills (H_Tactics: SKILL_NEVER) and the aggressive monster still gets attacked
local function plantChecks()
	return {
		["no skills cast on plants"] = function()
			for _, c in ipairs(HarnessCasts) do
				local m = c.kind == "obj" and HarnessMob(c.a)
				if m and m.ra and m.ra.ai == "06" then error(c.name .. " cast on " .. m.ra.name, 0) end
			end
			return true
		end,
		["the aggressive monster is fought"] = function()
			for _, m in ipairs(HarnessMonsters()) do
				if m.ra and m.ra.ai ~= "06" and (m.hitsTaken or 0) > 0 then return true end
			end
			return RA_MOB == nil
		end,
	}
end

-- Kiting by attack range: a passive monster (the Poring class patched to attack range 9) stands 5 cells
-- from the homunculus. KITE_FIRST = { distance, minimum step } of the first kite the AI starts.
local function kiteScenario(byRange, runChecks)
	local checks = {}
	-- KiteThresholdFor against synthetic MobInfo rows (the scenario's monster takes the class)
	local function thresholdFor(info, base, enabled)
		MobInfo[99990] = info
		HarnessMob(60001).class = 99990
		TactRowCache, MobInfoCache, ActorClassCache = {}, {}, {}
		KiteByRange = enabled
		return KiteThresholdFor(60001, base)
	end
	for name, check in pairs(runChecks) do checks[name] = check end
	checks["melee monster keeps the configured threshold"] = function() return thresholdFor({0,0,1,0,0,1}, 3, 1) == 3 end
	checks["ranged monster starts the kite earlier"] = function() return thresholdFor({0,0,1,0,0,9}, 3, 1) == 11 end
	checks["no kite when its range reaches KiteBounds"] = function() return thresholdFor({0,0,1,0,0,10}, 3, 1) == nil end
	checks["immobile monster only inside its range"] = function()
		return thresholdFor({0,0,1,0,8,9}, 3, 1) == 9 and thresholdFor({0,0,1,0,8,1}, 3, 1) == 1
	end
	checks["off: the configured threshold, whatever the range"] = function() return thresholdFor({0,0,1,0,0,9}, 3, 0) == 3 end
	checks["unknown monster or old MobInfo without range: configured threshold"] = function()
		return thresholdFor(nil, 3, 1) == 3 and thresholdFor({0,0,1,0,0}, 3, 1) == 3
	end
	return { homuntype = 2, skills = {}, mobs = { {106,100} }, passive = true, minAttacks = 0,
		set = { KiteMonsters = 1, ForceKite = 1, KiteByRange = byRange },
		tactics = { [1002] = { [3] = 2 } }, -- TACT_KITE = KITE_ALWAYS
		afterLoad = function()
			MobInfo[1002] = { 0, 0, 1, 0, 0, 9 }
			local real = DoKiteAdjust
			DoKiteAdjust = function(myid, enemy, minstep)
				if KITE_FIRST == nil then KITE_FIRST = { GetDistanceA(myid, enemy), minstep } end
				return real(myid, enemy, minstep)
			end
		end,
		checks = checks }
end

SCENARIOS = {
	mercenary_diagnostics = { homuntype = 2, skills = {}, mobs = single, checks = {
		["mercenary class IDs select known profiles before legacy stat fallbacks"] = function()
			local fakeMerc, fakeClass, fakeHP, fakeSP, fakeReportedType = 900001, 6017, 999, 777, 1
			local realGetV, realMercType = GetV, MercType
			local realSkillList, realSkillInfo = SkillList, SkillInfo
			local realTypeString = TypeString
			dofile("./AI/USER_AI/M_SkillList.lua")
			GetV = function(field, id, extra, extra2)
				if id == fakeMerc then
					if field == V_HOMUNTYPE then return nil end
					if field == V_TYPE then return fakeClass end
					if field == V_MERTYPE then return fakeReportedType end
					if field == V_MAXHP then return fakeHP end
					if field == V_MAXSP then return fakeSP end
					if field == V_SKILLATTACKRANGE and extra == MA_DOUBLE then return 9 end
				end
				return realGetV(field, id, extra, extra2)
			end
			MercType = GetMerType(fakeMerc)
			local archerType = MercType == ARCHER01
			local archerLog = GetMercenaryStartupDiagnostics(fakeMerc)
			fakeClass = 6027
			MercType = GetMerType(fakeMerc)
			local lancerType = MercType == LANCER01
			fakeClass = 6037
			local swordmanType = GetMerType(fakeMerc) == SWORDMAN01
			fakeClass = 6046
			local swordmanTenType = GetMerType(fakeMerc) == SWORDMAN10
			fakeClass = 1965
			local wildRoseType = GetMerType(fakeMerc) == WILDROSE
			fakeClass, fakeHP, fakeSP = 2342, 7513, 201
			MercType = GetMerType(fakeMerc)
			local kasaType = MercType == KASAMERC
			local kasaHasKnownSkills = SkillList[KASAMERC][MER_CRASH] == 5
				and SkillList[KASAMERC][MS_MAGNUM] == 5
			local skill, level = GetMobSkill(fakeMerc)
			local kasaSelectsMobSkill = skill == MS_MAGNUM and level == 5
			skill, level = GetDebuffSkill(fakeMerc)
			local kasaSelectsDebuff = skill == MER_CRASH and level == 5
			fakeClass = 2213
			MercType = GetMerType(fakeMerc)
			skill, level = GetGuardSkill(fakeMerc)
			local wanderSelectsGuard = skill == MS_PARRYING and level == 4
			skill, level = GetMobSkill(fakeMerc)
			local wanderSelectsMobSkill = skill == MS_BOWLINGBASH and level == 5
			fakeClass = 2217
			MercType = GetMerType(fakeMerc)
			skill, level = GetGuardSkill(fakeMerc)
			local teddySelectsDefender = skill == ML_DEFENDER and level == 1
			fakeClass = 3569
			MercType = GetMerType(fakeMerc)
			local popeType = MercType == POPEMERC
			local popeHasKnownSkills = SkillList[POPEMERC][MER_BLESSING] == 3
				and SkillList[POPEMERC][MER_DECAGI] == 1
				and SkillList[POPEMERC][MER_MAGNIFICAT] == 1
			skill, level = GetSOffensiveSkill(fakeMerc)
			local popeSelectsBlessing = skill == MER_BLESSING and level == 3
			skill, level = GetDebuffSkill(fakeMerc)
			local popeSelectsDebuff = skill == MER_DECAGI and level == 1
			fakeClass = 3570
			local casualPopeType = GetMerType(fakeMerc) == POPEMERC
			fakeClass = 2344
			local unsupportedType = GetMerType(fakeMerc) == UNKNOWNMER
			fakeClass, fakeHP, fakeSP = 999999, 300, 220
			local fallbackType = GetMerType(fakeMerc) == ARCHER01
			fakeClass, fakeHP, fakeSP, fakeReportedType = 6018, 999, 777, 3
			local reportedTypeIsPreserved = GetMerType(fakeMerc) == 3
			fakeReportedType = 1
			fakeClass, fakeHP, fakeSP = 2344, 7513, 201
			MercType = GetMerType(fakeMerc)
			local unknownLog = GetMercenaryStartupDiagnostics(fakeMerc)
			TypeString = "M"
			local mercenaryLogPath = GetStartupLogPath()
			TypeString = realTypeString
			GetV, MercType, SkillList, SkillInfo = realGetV, realMercType, realSkillList, realSkillInfo
			return archerType
				and archerLog:find("class=6017", 1, true) ~= nil
				and archerLog:find("reportedType=1", 1, true) ~= nil
				and archerLog:find("maxHP=999", 1, true) ~= nil
				and lancerType and swordmanType and swordmanTenType and wildRoseType and kasaType
				and kasaHasKnownSkills and kasaSelectsMobSkill and kasaSelectsDebuff
				and wanderSelectsGuard and wanderSelectsMobSkill and teddySelectsDefender
				and popeType and casualPopeType and popeHasKnownSkills
				and popeSelectsBlessing and popeSelectsDebuff
				and unsupportedType and fallbackType and reportedTypeIsPreserved
				and unknownLog:find("detectedType=100", 1, true) ~= nil
				and unknownLog:find("profileSkills=[]", 1, true) ~= nil
				and unknownLog:find("observedSkillRanges=[Double Strafe range 9]", 1, true) ~= nil
				and mercenaryLogPath == "AAIStartM.txt"
		end,
	} },
	-- freshly made homunculus: no skills learned, little SP; it must still fight
	amistr_fresh = { homuntype = 2, skills = {}, mobs = cluster, sp = 20, spregen = 1, minAttacks = 100,
		checks = {
			["only normal and Eleanor combo dancing remain"] = function()
				return SkillAnimationDance == nil and QueueSkillAnimationDance == nil
					and TrySkillAnimationDance == nil and IsSkillAnimationDanceEnabled == nil
					and UseDanceAttack == 1 and EleanorComboDance == 1
			end,
			["attack range reuses positions until the next tick"] = function()
				local realGetV, realRange = GetV, AttackRange
				local savedCache = ActorPosCache
				local savedSkill, savedLevel = MySkill, MySkillLevel
				local reads, targetX = 0, 103
				ActorPosCache = {}
				GetV = function(field, id, ...)
					if field == V_POSITION and (id == MyID or id == OwnerID) then
						reads = reads + 1
						if id == MyID then return 100, 100 end
						return targetX, 100
					end
					return realGetV(field, id, ...)
				end
				AttackRange = function(_, skill, level)
					assert(skill == 123 and level == 2, "skill arguments changed")
					return 3
				end
				MySkill, MySkillLevel = 123, 2
				local ok, err = pcall(function()
					assert(IsInAttackSight(MyID, OwnerID, 123, 2), "exact range rejected")
					assert(IsInAttackSight(MyID, OwnerID), "default skill rejected")
					assert(reads == 2, "positions read more than once per actor")
					targetX = 104
					ActorPosCache = {}
					assert(not IsInAttackSight(MyID, OwnerID, 123, 2), "out-of-range target accepted")
					assert(reads == 4, "positions not refreshed after cache reset")
					targetX = -1
					ActorPosCache = {}
					assert(not IsInAttackSight(MyID, OwnerID, 123, 2), "invisible target accepted")
				end)
				GetV, AttackRange = realGetV, realRange
				ActorPosCache = savedCache
				MySkill, MySkillLevel = savedSkill, savedLevel
				if not ok then error(err, 0) end
				return true
			end,
			["fallback settings use the names read by the AI"] = function()
				local defaults = setmetatable({}, { __index = _G })
				setfenv(assert(loadfile("./AI/USER_AI/Defaults.lua")), defaults)()
				local expected = {
					AoEFixedLevel = 1, UseBerserkMobbed = 0, UseBerserkSkill = 0,
					UseBerserkAttack = 0, Berserk_SkillAlways = 0, Berserk_Dance = 0,
					Berserk_IgnoreMinSP = 0, Berserk_ComboAlways = 0,
				}
				for name, value in pairs(expected) do
					assert(rawget(defaults, name) == value, "missing or incorrect fallback: " .. name)
				end
				assert(BerserkMode == 0, "BerserkMode was not initialized")
				return true
			end,
			["Lif level zero skips Urgent Escape without casting"] = function()
				local realBase, realDoSkill = GetHomunBaseType, DoSkill
				local realGuard = GetGuardSkill
				local savedLevel, savedBuff, savedTimeout = LifEscapeLevel, UseDefensiveBuff, GuardTimeout
				local savedAutoTimeout = AutoSkillTimeout
				local savedCooldown = AutoSkillCooldown[HLIF_AVOID]
				local casts, guardCalls = 0, 0
				GetHomunBaseType = function() return LIF end
				DoSkill = function(skill)
					if skill == HLIF_AVOID then casts = casts + 1 end
					return 0
				end
				GetGuardSkill = function(id)
					guardCalls = guardCalls + 1
					return realGuard(id)
				end
				LifEscapeLevel, UseDefensiveBuff, GuardTimeout = 0, 1, 0
				AutoSkillTimeout = 0
				AutoSkillCooldown[HLIF_AVOID] = 0
				local ok, err = pcall(function()
					local skill, level = GetGuardSkill(MyID)
					assert(skill == HLIF_AVOID and level == 0, "zero did not disable Urgent Escape")
					guardCalls = 0
					DoAutoBuffs(1)
					assert(guardCalls == 1 and casts == 0, "Urgent Escape level zero was not safely skipped")
					LifEscapeLevel = 5
					skill, level = GetGuardSkill(MyID)
					assert(skill == HLIF_AVOID and level == 5, "valid Urgent Escape level was changed")
				end)
				GetHomunBaseType, DoSkill = realBase, realDoSkill
				GetGuardSkill = realGuard
				LifEscapeLevel, UseDefensiveBuff, GuardTimeout = savedLevel, savedBuff, savedTimeout
				AutoSkillTimeout = savedAutoTimeout
				AutoSkillCooldown[HLIF_AVOID] = savedCooldown
				if not ok then error(err, 0) end
				return true
			end,
			["targeting diagnostics are off by default"] = function()
				local f = io.open("AAI_TARGETING.log", "r")
				if f then f:close(); return false end
				return LastTargetingLogTick == nil
			end,
			["AAIStartH.txt reports a clean install"] = function()
				local f = assert(io.open("AAIStartH.txt", "r"))
				local text = f:read("*a")
				f:close()
				return text:find("started successfully", 1, true) ~= nil and text:find("Logs enabled: AAI_ERROR", 1, true) ~= nil
			end,
			["AAIStartH.txt shows the release number"] = function()
				local f = assert(io.open("AAIStartH.txt", "r"))
				local text = f:read("*a")
				f:close()
				if type(CVersion) ~= "string" or not CVersion:match("^%d+%.%d+%.%d+$") then
					error("CVersion is not MAJOR.MINOR.PATCH: " .. tostring(CVersion), 0)
				end
				return text:find("\nRelease: " .. CVersion .. "\n", 1, true) ~= nil
			end,
			["the file-consistency numbers follow the release"] = function()
				local expected = CVersion:match("^(%d+%.%d+)%.%d+$")
				if not (Version == expected and MainVersion == expected and AUVersion == expected) then
					error(("release %s needs %s, got Version=%s Main=%s AU=%s"):format(
						CVersion, expected, tostring(Version), tostring(MainVersion), tostring(AUVersion)), 0)
				end
				return true
			end,
			["a file from another installation is reported"] = function()
				-- what AI.lua does: read MAJOR.MINOR out of each number (the old 1.56 and the
				-- release 2.0.0 alike) and compare it with Version
				local verspattern = "%d+%.%d+"
				return string.gfind(CVersion, verspattern)() == Version
					and string.gfind(AUVersion, verspattern)() == Version
					and string.gfind("1.56", verspattern)() ~= Version
					and string.gfind("1.30b or earlier", verspattern)() ~= Version
			end,
		} },
	amistr_fresh_alt = { homuntype = 6, skills = {}, mobs = cluster, sp = 20, spregen = 1, minAttacks = 100 },
	amistr_unlearned_bulwark = { homuntype = 2, skills = {}, mobs = single, private = true, passive = true,
		sp = 100, spregen = 1, minAttacks = 100, startTick = 10000000 },
	amistr_bulwark_exact_sp = { homuntype = 2, skills = { "HAMI_DEFENCE:1" }, mobs = single,
		sp = 20, spregen = 0, minAttacks = 100, startTick = 10000000, set = { AmiBulwarkLevel = 1 } },
	amistr_bulwark_learned = { homuntype = 2, skills = { "HAMI_DEFENCE" }, mobs = single,
		sp = 100, spregen = 1, minAttacks = 100, startTick = 10000000, expect = { "Amistr Bulwark" } },
	-- rAthena Bulwark Lv5 lasts 20 s but has a 30 s cooldown; recasting when the buff dropped
	-- (and again after every resurrection/relog) only got "Skill failed". The AI is reloaded
	-- mid-run like after a resurrection; the saved cooldown must still be honoured.
	amistr_bulwark_private_cooldown = { homuntype = 2, skills = { "HAMI_DEFENCE" }, mobs = single,
		private = true, sp = 300, spregen = 5, minAttacks = 100, startTick = 10000000,
		ticks = 1300, reloadAt = 450, expect = { "Amistr Bulwark" },
		checks = {
			["Bulwark is recast as soon as its rAthena cooldown ends"] = function()
				local n = 0
				for _, c in ipairs(HarnessCasts) do
					if c.ok and c.skill == HAMI_DEFENCE then n = n + 1 end
				end
				return n >= 4 and GetSkillInfo(HAMI_DEFENCE, 9, 5) == 30000
			end,
		} },
	amistr_unlearned_smart_bulwark = { homuntype = 2, skills = {}, mobs = single,
		sp = 300, spregen = 1, minAttacks = 100, startTick = 10000000, set = { UseSmartBulwark = 1 } },
	amistr_fresh_single = { homuntype = 2, skills = {}, mobs = single, sp = 20, spregen = 1, minAttacks = 100 },
	amistr_castle_defend = { homuntype = 2, skills = { "HAMI_CASTLE:5" }, mobs = cluster, sp = 100, spregen = 1, minAttacks = 0,
		set = { UseCastleDefend = 1, CastleDefendThreshold = 1 }, maxRefused = 2 },
	-- passive monsters (nobody attacking): the homunculus must still go and attack them
	amistr_fresh_passive = { homuntype = 2, skills = {}, mobs = cluster, passive = true, sp = 20, spregen = 1, minAttacks = 50 },
	amistr_fresh_private = { homuntype = 2, skills = {}, mobs = cluster, private = true, sp = 20, spregen = 1, minAttacks = 100 },
	amistr_fresh_private_passive = { homuntype = 2, skills = {}, mobs = cluster, private = true, passive = true,
		sp = 20, spregen = 1, minAttacks = 50 },
	-- rAthena IDs but the config was left on SERVER_OFFICIAL: monsters looked like players and were never attacked
	amistr_private_ids_official_config = { homuntype = 2, skills = {}, mobs = cluster, privateIds = true, passive = true,
		sp = 20, spregen = 1, minAttacks = 50 },
	-- the client's IsMonster() reports our own homunculus as a monster: it used to target itself
	-- (always the closest "monster") and never attack anything
	amistr_self_reported_monster = { homuntype = 2, skills = {}, mobs = cluster, private = true, passive = true,
		selfMonster = true, sp = 20, spregen = 1, minAttacks = 50 },
	amistr_self_reported_monster_official = { homuntype = 2, skills = {}, mobs = cluster, passive = true,
		selfMonster = true, sp = 20, spregen = 1, minAttacks = 50 },
	amistr_targeting_log = { homuntype = 2, skills = {}, mobs = single, privateIds = true, passive = true,
		sp = 20, spregen = 1, minAttacks = 50,
		set = { LogEnable = { AAI_ERROR = 1, AAI_TARGETING = 1 } },
		checks = {
			["targeting snapshots include classification and are rate limited"] = function()
				local f = assert(io.open("AAI_TARGETING.log", "r"))
				local text = f:read("*a")
				f:close()
				local _, count = text:gsub("Snapshot tick=", "")
				return count == 6 and text:find("Actor 110000001 nativeMonster=1 player=0", 1, true) ~= nil
					and text:find("inTargets=true", 1, true) ~= nil
					and text:find("KS=not KS, not targeted by anything", 1, true) ~= nil
			end,
		} },
	amistr_targeting_passive_log = { homuntype = 2, skills = {}, mobs = single, private = true, passive = true,
		sp = 20, spregen = 1, minAttacks = 0,
		set = { SuperPassive = 1, LogEnable = { AAI_ERROR = 1, AAI_TARGETING = 1 } },
		checks = {
			["passive blocker is visible without changing targeting"] = function()
				local f = assert(io.open("AAI_TARGETING.log", "r"))
				local text = f:read("*a")
				f:close()
				return MyEnemy == 0 and text:find("SuperPassive=1", 1, true) ~= nil
					and text:find("inTargets=true", 1, true) ~= nil
			end,
		} },
	bayeri = { homuntype = 49, skills = BAYERI_SKILLS, mobs = cluster,
		expect = { "Heilige Stange", "Stahl Horn", "Stein Wand", "Goldene Tone", "Angriffs Modus" },
		checks = {
			["skill level probing can be turned off"] = function()
				local saved = SkillLevelProbing
				SkillLevelProbing = 0
				local cap = GetSkillLevelCap(MH_STAHL_HORN)
				local level = GetCastableSkillLevel(MH_STAHL_HORN, 3)
				SkillLevelProbing = saved
				return cap == SkillList[BAYERI][MH_STAHL_HORN] and level == 3
			end,
		} },
	-- damage-aware defence: HP drops inside the 3 s window trigger it only below DamageDangerHP;
	-- heals and old samples do not count
	damage_danger = { homuntype = 49, skills = BAYERI_SKILLS, mobs = single, set = { UseDamageDanger = 1 },
		checks = {
			["InDanger follows the HP lost in the window"] = function()
				local realGetV, realTick = GetV, GetTick
				local hp, t = 20000, 100000
				GetTick = function() return t end
				GetV = function(f, id)
					if id == HOMUN and f == V_HP then return hp end
					if id == HOMUN and f == V_MAXHP then return 20000 end
					return realGetV(f, id)
				end
				ActorHPCache = {}
				DamageSamples, DamageLastHP = {}, nil
				DamageSample(HOMUN)
				local calm = InDanger(HOMUN) == 0
				hp = 9000; t = t + 500; ActorHPCache = {}; DamageSample(HOMUN)
				local hurt = InDanger(HOMUN) == 1
				hp = 20000; t = t + 500; ActorHPCache = {}; DamageSample(HOMUN)
				local healed = InDanger(HOMUN) == 0
				hp = 9000; t = t + 500; ActorHPCache = {}; DamageSample(HOMUN)
				t = t + 4000; ActorHPCache = {}; DamageSample(HOMUN)
				local expired = InDanger(HOMUN) == 0
				GetV, GetTick = realGetV, realTick
				DamageSamples, DamageLastHP, ActorHPCache = {}, nil, {}
				return calm and hurt and healed and expired
			end,
		} },
	-- AoE must not be wasted on a single target (AutoMobCount = 2)
	-- low SP compares by damage per SP, where Glanzen Spies beats Stahl Horn, so it may appear late
	bayeri_single = { homuntype = 49, skills = BAYERI_SKILLS, mobs = single, set = { UseBayeriGlanzenSpies = 1 },
		expect = { "Stahl Horn" }, forbid = { "Heilige Stange", "Stein Wand" } },
	-- Glanzen Spies ignores DEF: it only replaces Stahl Horn against a high-DEF target
	bayeri_spies_high_def = { homuntype = 49, skills = BAYERI_SKILLS, mobs = single, set = { UseBayeriGlanzenSpies = 1 },
		afterLoad = function()
			local info = {}
			for i, v in ipairs(MobInfo[1002]) do info[i] = v end
			info[7] = 400
			MobInfo[1002] = info
		end,
		expect = { "Glanzen Spies" } },
	-- a pair of monsters only gets the DEF-ignoring area skills when their DEF is high
	bayeri_pair_low_def = { homuntype = 49, skills = BAYERI_SKILLS, mobs = { {103,100}, {104,101} },
		forbid = { "Heilige Pferd", "Heilige Stange" }, expect = { "Stahl Horn" } },
	bayeri_pair_high_def = { homuntype = 49, skills = BAYERI_SKILLS, mobs = { {103,100}, {104,101} },
		afterLoad = function()
			local info = {}
			for i, v in ipairs(MobInfo[1002]) do info[i] = v end
			info[7] = 300
			MobInfo[1002] = info
		end,
		expect = { "Heilige Pferd" } },
	-- both AoEs on and fully learned: the cheap ranged Stange must not starve the caster-centered Pferd
	-- rAthena timing (no 1 s after-cast delay): Pferd scores higher, Stange fills its cooldown
	bayeri_stange_pferd = { homuntype = 49, skills = BAYERI_SKILLS, mobs = cluster, private = true,
		set = { UseBayeriHeiligePferd = 1 },
		expect = { "Heilige Stange", "Heilige Pferd" } },
	bayeri_pferd = { homuntype = 49, skills = BAYERI_SKILLS, mobs = cluster,
		set = { UseBayeriHeiligePferd = 1, UseBayeriHailegeStar = 0 },
		expect = { "Heilige Pferd" }, forbid = { "Heilige Stange" } },
	-- regression: Stein Wand used to be spammed without checking SP (the harness fails any cast without SP)
	bayeri_low_sp = { homuntype = 49, skills = BAYERI_SKILLS, mobs = cluster, sp = 150, spregen = 5,
			minAttacks = 100 },
	-- partly levelled homunculus: hard-coded Lv5 casts (Stein Wand) and configured levels above the
	-- learned one must be lowered before casting. Unlearned Pferd has ambiguous range 1,
	-- so it requires the same eight bounded probes as bayeri_pferd_unlearned below.
	-- Heilige Stange is off like in bayeri_pferd: Lv2 casts in 3 s with no cooldown, so the AI would
	-- chain it from range 9 and never get close enough for the caster-centered Pferd (or melee).
	-- Glanzen Spies is off too, or it spends the SP the Pferd probes need.
	bayeri_partial = { homuntype = 49, mobs = cluster, maxRefused = 8, minAttacks = 100, ticks = 500,
		-- a pair of low-DEF monsters would not get Pferd (BAYERI_PAIR_MIN_DEF); these scenarios need the attempts
		afterLoad = function() local i = {} for k, v in ipairs(MobInfo[1002]) do i[k] = v end i[7] = 300 MobInfo[1002] = i end,
		skills = { "MH_STAHL_HORN:3", "MH_HEILIGE_STANGE:2", "MH_GOLDENE_FERSE", "MH_ANGRIFFS_MODUS",
			"MH_STEINWAND:1", "MH_GLANZEN_SPIES", "MH_GOLDENE_TONE" },
		set = { UseBayeriHeiligePferd = 1, UseBayeriHailegeStar = 0, UseBayeriGlanzenSpies = 0 },
		expect = { "Stahl Horn", "Stein Wand" }, forbid = { "Heilige Pferd", "Heilige Stange" },
		checks = {
			["unlearned Pferd probes stop"] = function() return LearnedSkill[MH_HEILIGE_PFERD].cap == 0 end,
			["learned levels detected"] = function()
				return GetSkillLevelCap(MH_STAHL_HORN) == 3 and GetSkillLevelCap(MH_HEILIGE_STANGE) == 2
					and GetSkillLevelCap(MH_STEINWAND) == 1
			end,
			["Stahl Horn lowered to the learned Lv3"] = function()
				for _, c in ipairs(HarnessCasts) do
					if c.skill == MH_STAHL_HORN and c.lvl > 3 then return false end
				end
				return true
			end,
		} },
	-- the cheap Stange chain above, with Stange on: casts stay at the learned Lv2
	bayeri_partial_stange = { homuntype = 49, mobs = cluster, minAttacks = 0,
		skills = { "MH_STAHL_HORN:3", "MH_HEILIGE_STANGE:2", "MH_STEINWAND:1" },
		set = { UseBayeriHeiligePferd = 0 },
		expect = { "Heilige Stange" },
		checks = {
			["Heilige Stange stays at the learned Lv2"] = function()
				for _, c in ipairs(HarnessCasts) do
					if c.skill == MH_HEILIGE_STANGE and c.lvl ~= 2 then return false end
				end
				return GetSkillLevelCap(MH_HEILIGE_STANGE) == 2
			end,
		} },
	-- Heilige Pferd not learned but enabled: its Lv1-4 have range 1 so the probe can't tell. The AI
	-- steps down after refusals and remembers it in data/; after a map change (AI reload) it doesn't
	-- try again until LEARNED_SKILL_RECHECK_SECONDS have passed.
	bayeri_pferd_unlearned = { homuntype = 49, mobs = { {102,100}, {102,101}, {102,99} },
		maxRefused = 8, ticks = 500, reloadAt = 400,
		-- a pair of low-DEF monsters would not get Pferd (BAYERI_PAIR_MIN_DEF); these scenarios need the attempts
		afterLoad = function() local i = {} for k, v in ipairs(MobInfo[1002]) do i[k] = v end i[7] = 300 MobInfo[1002] = i end,
		skills = { "MH_STAHL_HORN", "MH_GOLDENE_FERSE", "MH_ANGRIFFS_MODUS", "MH_STEINWAND", "MH_GOLDENE_TONE" },
		-- Exhaust the level ladder even after scoring uses the actual low level: Stahl Horn would
		-- otherwise win against Lv1 Pferd, leaving its last (unattempted) level unknown.
		set = { UseBayeriHeiligePferd = 1, UseBayeriHailegeStar = 0, UseBayeriStahlHorn = 0,
			UseBayeriGlanzenSpies = 0, AutoMobCount = 1 },
		forbid = { "Heilige Pferd" },
		checks = {
			["no refused casts after reload"] = function() return HarnessRefusedSince(1000 + 399 * 100) == 0 end,
			["Pferd known as not learned"] = function() return LearnedSkill[MH_HEILIGE_PFERD].cap == 0 end,
		} },

	-- regression: swapped duration/reuse made Magma Flow recast forever and Dieter never attacked
	dieter = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster, minAttacks = 20,
		expect = { "Lava Slide", "Magma Flow", "Pyroclastic", "Tempering" } },
	dieter_private = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster, private = true, minAttacks = 20,
		expect = { "Lava Slide", "Magma Flow" },
		checks = {
			["private Lava Slide AoE stays 7x7 (rAthena Unit Layout 3)"] = function()
				return GetSkillAoESize(MH_LAVA_SLIDE, 1) == 7 and GetSkillAoESize(MH_LAVA_SLIDE, 10) == 7
			end,
		} },
	safe_map_self_buffs = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster,
		npcs = { { class = 77777, x = 106, y = 100 } },
		set = { SuppressSelfBuffsInSafeMaps = 1, SafeMapNPCs = "77777@106:100", UseDieterGraniticArmor = 3 },
		expect = { "Lava Slide" },
		forbid = { "Magma Flow", "Granitic Armor", "Pyroclastic", "Tempering" },
		checks = {
			["suppression does not fabricate buff timers"] = function()
				return SOffensiveTimeout <= GetTick() and SOwnerBuffTimeout <= GetTick()
			end,
		} },
	safe_map_feature_off = { homuntype = 51, skills = DIETER_SKILLS, mobs = single,
		npcs = { { class = 77777, x = 106, y = 100 } },
		set = { SuppressSelfBuffsInSafeMaps = 0, SafeMapNPCs = "77777" },
		expect = { "Magma Flow", "Pyroclastic", "Tempering" } },
	safe_map_empty_markers = { homuntype = 51, skills = DIETER_SKILLS, mobs = single,
		npcs = { { class = 77777, x = 106, y = 100 } },
		set = { SuppressSelfBuffsInSafeMaps = 1, SafeMapNPCs = "" },
		expect = { "Magma Flow", "Pyroclastic", "Tempering" } },
	safe_map_wrong_coordinates = { homuntype = 51, skills = DIETER_SKILLS, mobs = single,
		npcs = { { class = 77777, x = 106, y = 100 } },
		set = { SuppressSelfBuffsInSafeMaps = 1, SafeMapNPCs = "77777@107:100,88888" },
		expect = { "Magma Flow", "Pyroclastic", "Tempering" } },
	safe_map_monster_not_npc = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster,
		set = { SuppressSelfBuffsInSafeMaps = 1, SafeMapNPCs = "1002" },
		expect = { "Magma Flow", "Pyroclastic", "Tempering" } },
	safe_map_marker_leaves_view = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster,
		npcs = { { class = 77777, x = 106, y = 100 } },
		set = { SuppressSelfBuffsInSafeMaps = 1, SafeMapNPCs = "77777" },
		onTick = function(world, now) if now >= 4000 then world[100000001] = nil end end,
		forbid = { "Magma Flow", "Pyroclastic", "Tempering" }, expect = { "Lava Slide" } },
	safe_map_reload_clears_detection = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster,
		npcs = { { class = 77777, x = 106, y = 100 } }, reloadAt = 150,
		set = { SuppressSelfBuffsInSafeMaps = 1, SafeMapNPCs = "77777" },
		onTick = function(world, now) if now >= 4000 then world[100000001] = nil end end,
		expect = { "Magma Flow", "Pyroclastic", "Tempering" },
		checks = {
			["self buffs resume only after entering the unrecognized map"] = function()
				for _, cast in ipairs(HarnessCasts) do
					if cast.skill == MH_MAGMA_FLOW and cast.t < 15900 then return false end
				end
				return true
			end,
		} },
	safe_map_owner_buff_kept = { homuntype = 50, skills = SERA_SKILLS, mobs = single,
		npcs = { { class = 88888, x = 106, y = 100 } },
		set = { SuppressSelfBuffsInSafeMaps = 1, SafeMapNPCs = "88888" },
		expect = { "Pain Killer" } },
	safe_map_invalid_markers = { homuntype = 51, skills = DIETER_SKILLS, mobs = single,
		npcs = { { class = 77777, x = 106, y = 100 } },
		set = { SuppressSelfBuffsInSafeMaps = 1, SafeMapNPCs = "77777@oops,0,-1,print(1)" },
		expect = { "Magma Flow", "Pyroclastic", "Tempering" } },
	safe_map_manual_self_buff = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster,
		npcs = { { class = 77777, x = 106, y = 100 } },
		set = { SuppressSelfBuffsInSafeMaps = 1, SafeMapNPCs = "77777" },
		onTick = function(_, now, _, homun)
			GetMsg = function()
				if now >= 5000 and not HarnessSafeMapManualSent then
					HarnessSafeMapManualSent = true
					return { SKILL_OBJECT_CMD, 5, MH_MAGMA_FLOW, homun }
				end
				return { NONE_CMD }
			end
		end,
		expect = { "Magma Flow" }, forbid = { "Pyroclastic", "Tempering" },
		checks = {
			["the only Magma Flow cast was the manual command"] = function()
				local count = 0
				for _, cast in ipairs(HarnessCasts) do
					if cast.skill == MH_MAGMA_FLOW then
						count = count + 1
						if cast.t < 5000 then return false end
					end
				end
				return count == 1
			end,
		} },
	safe_map_healing_kept = { homuntype = 1, skills = { "HLIF_HEAL" }, mobs = single,
		npcs = { { class = 77777, x = 106, y = 100 } },
		set = { SuppressSelfBuffsInSafeMaps = 1, SafeMapNPCs = "77777", UseAutoHeal = 1, HealOwnerHP = 80 },
		onTick = function(world, _, owner) world[owner].hp = 1000 end,
		checks = {
			["healing requests still reach the server"] = function()
				for _, cast in ipairs(HarnessCasts) do
					if cast.skill == HLIF_HEAL and cast.ok then return true end
				end
				return false
			end,
		} },
	safe_map_private_self_buffs = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster, private = true,
		npcs = { { id = 110000099, class = 77777, x = 106, y = 100 } },
		set = { SuppressSelfBuffsInSafeMaps = 1, SafeMapNPCs = "77777@106:100" },
		expect = { "Lava Slide" }, forbid = { "Magma Flow", "Pyroclastic", "Tempering" } },
	safe_map_bayeri_self_buffs = { homuntype = 49, skills = BAYERI_SKILLS, mobs = cluster,
		npcs = { { class = 77777, x = 106, y = 100 } },
		set = { SuppressSelfBuffsInSafeMaps = 1, SafeMapNPCs = "77777", UseDamageDanger = 1,
			UseSteinWandTele = 1, UseBayeriGoldenPherze = 3 },
		onTick = function(world, now, owner, homun)
			if now >= 5000 then world[homun].hp = 5000 end
		end,
		expect = { "Stahl Horn" }, forbid = { "Angriffs Modus", "Goldene Ferse", "Goldene Tone", "Stein Wand" } },
	skill_level_recovery = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster,
		checks = {
			["cached zero stays enabled and recovers after the retry interval"] = function()
				return withSkillRecoveryState(function(clock)
					local skill = MH_LAVA_SLIDE
					LearnedSkillSaved[skill] = { 0, clock.now - 3600 }
					UseDieterLavaSlide = 1
					LintSkillOptions(MyID, "")
					return UseDieterLavaSlide == 1 and GetCastableSkillLevel(skill, 10) == 1
				end)
			end,
			["retry becomes available without a map change"] = function()
				return withSkillRecoveryState(function(clock)
					local skill = MH_LAVA_SLIDE
					LearnedSkillSaved[skill] = { 0, clock.now }
					local waiting = GetCastableSkillLevel(skill, 10) == 0
					clock.now = clock.now + 3600
					return waiting and GetCastableSkillLevel(skill, 10) == 1
				end)
			end,
			["eligibility checks do not consume or persist a level-up attempt"] = function()
				return withSkillRecoveryState(function(clock)
					local skill = MH_LAVA_SLIDE
					LearnedSkillSaved[skill] = { 2, clock.now - 3600 }
					return GetCastableSkillLevel(skill, 10) == 3
						and GetCastableSkillLevel(skill, 10) == 3 and clock.saves == 0
				end)
			end,
			["a paused attack is not offered ahead of usable attack skills"] = function()
				return withSkillRecoveryState(function(clock)
					LearnedSkillSaved[MH_LAVA_SLIDE] = { 0, clock.now }
					UseDieterLavaSlide = 1
					LavaSlideMode = 0
					for _, candidate in ipairs(GetTargetedSkills(MyID)) do
						if candidate[2] == MH_LAVA_SLIDE then return false end
					end
					return true
				end)
			end,
			["only an actual cast consumes the probe; refusals wait before retrying"] = function()
				return withSkillRecoveryState(function(clock)
					local skill = MH_LAVA_SLIDE
					LearnedSkillSaved[skill] = { 0, clock.now - 3600 }
					if DoSkill(skill, 10, MyID) ~= 1 or clock.saves ~= 1 or clock.casts ~= 1 then return false end
					SkillCastResult(skill, 1, false)
					if GetCastableSkillLevel(skill, 10) ~= 0 then return false end
					clock.now = clock.now + 3600
					return GetCastableSkillLevel(skill, 10) == 1
				end)
			end,
			["low SP does not consume a pending recovery attempt"] = function()
				return withSkillRecoveryState(function(clock, saved)
					local skill = MH_LAVA_SLIDE
					LearnedSkillSaved[skill] = { 0, clock.now - 3600 }
					GetV = function(v, id, ...)
						if v == V_SP and id == MyID then return 0 end
						return saved.GetV(v, id, ...)
					end
					return DoSkill(skill, 10, MyID) == 0 and clock.saves == 0
						and GetCastableSkillLevel(skill, 10) == 1
				end)
			end,
			["a successful recovery persists its level and permits further recovery"] = function()
				return withSkillRecoveryState(function(clock)
					local skill = MH_LAVA_SLIDE
					LearnedSkillSaved[skill] = { 0, clock.now - 3600 }
					if DoSkill(skill, 10, MyID) ~= 1 then return false end
					SkillCastResult(skill, 1, true)
					return GetSkillLevelCap(skill) == 1 and LearnedSkillSaved[skill][1] == 1
						and GetCastableSkillLevel(skill, 10) == 2
				end)
			end,
			["never-probe still clamps an excessive level to the catalog"] = function()
				return withSkillRecoveryState(function()
					SkillLevelProbing = 0
					return GetCastableSkillLevel(MH_LAVA_SLIDE, 99) == 10
				end)
			end,
			["malformed saved levels are ignored"] = function()
				return withSkillRecoveryState(function(clock)
					local skill = MH_LAVA_SLIDE
					for _, bad in ipairs({ -1, 1.5, "0", false, math.huge, 0/0 }) do
						LearnedSkill = {}
						LearnedSkillSaved[skill] = { bad, clock.now }
						if GetSkillLevelCap(skill) ~= 10 then return false end
					end
					return true
				end)
			end,
			["a malformed cache does not prevent saving a valid learned level"] = function()
				return withSkillRecoveryState(function(clock, saved)
					LearnedSkillSaved = { broken = false, [MH_MAGMA_FLOW] = { false, clock.now } }
					saved.SaveLearnedSkillCap(MH_LAVA_SLIDE, 2)
					LearnedSkillSaved = nil
					GetSkillLevelCap(MH_LAVA_SLIDE)
					return LearnedSkill[MH_LAVA_SLIDE].cap == 2
				end)
			end,
			["a non-table cache is ignored"] = function()
				return withSkillRecoveryState(function()
					LearnedSkillSaved = "invalid"
					return GetSkillLevelCap(MH_LAVA_SLIDE) == 10
				end)
			end,
			["a backwards wall clock cannot suppress retries indefinitely"] = function()
				return withSkillRecoveryState(function(clock)
					local skill = MH_LAVA_SLIDE
					LearnedSkillSaved[skill] = { 0, clock.now + 86400 }
					GetSkillLevelCap(skill)
					clock.now = clock.now + 3600
					return GetCastableSkillLevel(skill, 10) == 1
				end)
			end,
			["a backwards wall clock during a session also bounds the retry delay"] = function()
				return withSkillRecoveryState(function(clock)
					LearnedSkillSaved[MH_LAVA_SLIDE] = { 0, clock.now }
					GetSkillLevelCap(MH_LAVA_SLIDE)
					clock.now = clock.now - 86400
					GetSkillLevelCap(MH_LAVA_SLIDE)
					clock.now = clock.now + 3600
					return GetCastableSkillLevel(MH_LAVA_SLIDE, 10) == 1
				end)
			end,
			["SP exactly at the cast cost does not lower the learned level"] = function()
				return withSkillRecoveryState(function(_, saved)
					local skill = MH_LAVA_SLIDE
					GetV = function(v, id, ...)
						if v == V_SP and id == MyID then return GetSkillInfo(skill, 3, 10) end
						return saved.GetV(v, id, ...)
					end
					GetSkillLevelCap(skill)
					SkillCastResult(skill, 10, false)
					SkillCastResult(skill, 10, false)
					return LearnedSkill[skill].cap == 10
				end)
			end,
			["invalid client answers are not exact learned levels, including on private servers"] = function()
				return withSkillRecoveryState(function(_, saved)
					GetLearnedSkillLevel = saved.GetLearnedSkillLevel
					for _, server in ipairs({ SERVER_OFFICIAL, SERVER_PRIVATE }) do
						ServerType = server
						local answers = { false, 0, -1, "8", math.huge, 1.5 }
						for i = 0, #answers do
							local answer = answers[i] -- index zero also checks a missing (nil) answer
							LearnedSkill = {}
							GetV = function(v, id, ...)
								if v == V_SKILLATTACKRANGE_LEVEL then return answer end
								return saved.GetV(v, id, ...)
							end
							local cap = GetSkillLevelCap(MH_LAVA_SLIDE)
							if cap ~= 10 or LearnedSkill[MH_LAVA_SLIDE].exact then return false end
						end
					end
					return true
				end)
			end,
			["an exact unlearned skill remains disabled without recovery probes"] = function()
				return withSkillRecoveryState(function()
					GetLearnedSkillLevel = function() return 0, true, 10 end
					ServerType = SERVER_PRIVATE
					UseDieterLavaSlide = 1
					LintSkillOptions(MyID, "")
					return UseDieterLavaSlide == 0 and GetCastableSkillLevel(MH_LAVA_SLIDE, 10) == 0
				end)
			end,
		} },
	dieter_buff_exact_sp = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster,
		sp = 50, spregen = 0,
		set = { OldHomunType = 0, UseDieterMagmaFlow = 3, UseDieterGraniticArmor = 0,
			UseDieterPyroclastic = 0, UseDieterTempering = 0, UseDieterLavaSlide = 0,
			UseDieterVolcanicAsh = 0, UseDieterBlastForge = 0 },
		forbid = { "Magma Flow" },
		checks = {
			["SP-skipped Magma Flow never acquires a phantom duration"] = function()
				return SOffensiveTimeout <= GetTick()
			end,
		} },
	-- Real startup/cache/cast path: a poisoned zero must recover without deleting user files.
	dieter_cached_zero_recovery = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster,
		probeFiller = { "MH_LAVA_SLIDE" },
		set = { LavaSlideMode = 0, UseDieterLavaSlide = 1, OldHomunType = 0 },
		afterLoad = function()
			local f = assert(io.open("./AI/USER_AI/data/H_2000001Skills.lua", "w"))
			f:write("LearnedSkillSaved["..MH_LAVA_SLIDE.."]={0,"..(os.time() - 3600).."}\n")
			f:close()
		end,
		expect = { "Lava Slide" },
		checks = {
			["startup did not disable the configured skill"] = function()
				return UseDieterLavaSlide == 1 and LearnedSkill[MH_LAVA_SLIDE].cap > 0
			end,
		} },
	dieter_runtime_zero_recovery = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster,
		probeFiller = { "MH_LAVA_SLIDE" },
		set = { LavaSlideMode = 0, UseDieterLavaSlide = 1, OldHomunType = 0 },
		afterLoad = function()
			LearnedSkillSaved = { [MH_LAVA_SLIDE] = { 0, os.time() } }
		end,
		onTick = function(_, now)
			if now >= 8000 and not HarnessRecoveryClockAdvanced then
				local realTime = os.time
				os.time = function(t) return realTime(t) + (t and 0 or 3600) end
				HarnessRecoveryClockAdvanced = true
			end
		end,
		expect = { "Lava Slide" },
		checks = {
			["no cast before the retry interval, recovery without reload afterwards"] = function()
				local found = false
				for _, cast in ipairs(HarnessCasts) do
					if cast.skill == MH_LAVA_SLIDE then
						if cast.t < 8000 then return false end
						found = true
					end
				end
				return found and LearnedSkill[MH_LAVA_SLIDE].cap > 0
			end,
		} },
	dieter_paused_buffs = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster,
		set = { UseDieterMagmaFlow = 3, UseDieterGraniticArmor = 3,
			UseDieterPyroclastic = 3, UseDieterTempering = 3 },
		afterLoad = function()
			-- Preserve configured options, but remember recent refusals until the retry deadline.
			local realLint = LintSkillOptions
			LintSkillOptions = function(...)
				local log = realLint(...)
				for _, skill in ipairs({ MH_MAGMA_FLOW, MH_GRANITIC_ARMOR, MH_PYROCLASTIC, MH_TEMPERING }) do
					LearnedSkill[skill] = { cap = 0, upper = 10, exact = false, ok = 0, rejects = 0,
						probeUp = false, recheckAt = os.time() + 3600 }
				end
				return log
			end
		end,
		expect = { "Lava Slide" },
		forbid = { "Magma Flow", "Granitic Armor", "Pyroclastic", "Tempering" },
		checks = {
			["skipped buffs do not create active-buff timers or starve attacks"] = function()
				return SOffensiveTimeout <= GetTick() and SDefensiveTimeout <= GetTick()
					and SOwnerBuffTimeout <= GetTick() and SOwner2ndBuffTimeout <= GetTick()
			end,
		} },
	-- The official client answers some learned skills with the "not learned" filler (see
	-- ProbeAnswerPlausible). On LATAM that came back for Lava Slide: the startup lint disabled
	-- UseDieterLavaSlide and DoSkill skipped it, so the Dieter never cast it. The enabled skill has
	-- to be tried; the server is the only authority on its level. OldHomunType 0 keeps inherited
	-- base-homunculus skills (which this Dieter has not learned either) out of the run.
	dieter_official_probe_filler = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster, minAttacks = 0,
		sp = 4000, spregen = 100,
		set = { LavaSlideMode = 0, UseDieterLavaSlide = 1, AutoMobCount = 1, OldHomunType = 0 },
		probeFiller = { "MH_LAVA_SLIDE" },
		expect = { "Lava Slide" },
		checks = {
			["the enabled option survives the probe"] = function() return UseDieterLavaSlide == 1 end,
			["a refusal lowers the level only until the skill works"] = function()
				local skill = MH_LAVA_SLIDE
				local saved = LearnedSkill[skill]
				-- never cast: two refusals at the same level lower it by one
				LearnedSkill[skill] = { cap = 10, upper = 10, exact = false, ok = 0, rejects = 0,
					probeUp = false, unproven = true }
				SkillCastResult(skill, 10, false)
				SkillCastResult(skill, 10, false)
				local stepped = LearnedSkill[skill].cap == 9
				-- already cast once: the level is proven, refusals are range/interrupt problems
				LearnedSkill[skill] = { cap = 10, upper = 10, exact = false, ok = 10, rejects = 0,
					probeUp = false }
				SkillCastResult(skill, 10, false)
				SkillCastResult(skill, 10, false)
				local kept = LearnedSkill[skill].cap == 10
				LearnedSkill[skill] = saved
				return stepped and kept
			end,
		} },
	-- the same client answer for a skill the homunculus never learned: the ladder ends at 0, so the
	-- AI stops requesting a cast the server refuses instead of resending it forever
	dieter_official_probe_unlearned = { homuntype = 51, skills = DIETER_SKILLS_NO_LAVA, mobs = cluster,
		minAttacks = 0, sp = 4000, spregen = 100,
		set = { LavaSlideMode = 0, UseDieterLavaSlide = 1, AutoMobCount = 1, OldHomunType = 0 },
		probeFiller = { "MH_LAVA_SLIDE" },
		forbid = { "Lava Slide" },
		maxRefused = 8, -- the refused casts are the level ladder doing its job
		checks = {
			["refusals take an unlearned skill down to level 0"] = function()
				local skill = MH_LAVA_SLIDE
				local saved = LearnedSkill[skill]
				LearnedSkill[skill] = { cap = 10, upper = 10, exact = false, ok = 0, rejects = 0,
					probeUp = false, unproven = true }
				for _ = 1, 10 * SKILL_REJECTS_TO_STEP_DOWN do
					SkillCastResult(skill, LearnedSkill[skill].cap, false)
				end
				local zero = LearnedSkill[skill].cap == 0
				LearnedSkill[skill] = saved
				return zero
			end,
			["the startup lint preserves the option while a refused skill waits for retry"] = function()
				local saved = LearnedSkill[MH_LAVA_SLIDE]
				UseDieterLavaSlide = 1
				LearnedSkill[MH_LAVA_SLIDE] = { cap = 0, upper = 10, exact = false, ok = 0, rejects = 0,
					probeUp = false, unproven = true }
				local log = LintSkillOptions(MyID, "")
				local enabled = UseDieterLavaSlide == 1
				local explained = log:find("retry", 1, true) ~= nil
				LearnedSkill[MH_LAVA_SLIDE] = saved
				return enabled and explained
			end,
		} },
	dieter_tempering_refusal = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster,
		private = true, minAttacks = 20,
		set = { UseDieterPyroclastic = 3, UseDieterTempering = 3 },
		afterLoad = function()
			local realSkillObject = SkillObject
			local realFailSkillUse = FailSkillUse
			HarnessTemperingFailures = 0
			FailSkillUse = function(mode)
				if CastSkill == MH_TEMPERING then
					HarnessTemperingFailures = HarnessTemperingFailures + 1
				end
				return realFailSkillUse(mode)
			end
			SkillObject = function(id, level, skill, target)
				if skill == MH_TEMPERING then return end
				return realSkillObject(id, level, skill, target)
			end
		end,
		expect = { "Pyroclastic", "Lava Slide" },
		checks = {
			["refused Tempering does not reset the active Pyroclastic buff"] = function()
				local pyro = 0
				for _, cast in ipairs(HarnessCasts) do
					if cast.skill == MH_PYROCLASTIC then pyro = pyro + 1 end
				end
				return HarnessTemperingFailures > 0 and pyro == 1 and SOwnerBuffTimeout > GetTick()
			end,
		} },
	-- regression: GetTick() resets with Windows, so yesterday's saved buff expiry looked hours away
	dieter_stale_buff_timers = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster,
		private = true, minAttacks = 20,
		set = { UseDieterPyroclastic = 3, UseDieterTempering = 3 },
		afterLoad = function()
			local realDofile = dofile
			dofile = function(path)
				local ok, result = pcall(realDofile, path)
				if path:find("Timeouts.lua", 1, true) then
					SOwnerBuffTimeout = GetTick() + 2600000
					SOwner2ndBuffTimeout = GetTick() + 2600000
				elseif not ok then
					error(result, 0)
				end
				return result
			end
		end,
		expect = { "Pyroclastic", "Tempering" } },
	-- regression: Blast Forge has range 1, which the old learned-skill check read as "not learned"
	dieter_forge = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster,
		set = { UseDieterBlastForge = 1 }, expect = { "Blast Forge" } },
	-- Lava Slide allows one active instance, so Volcanic Ash (a debuff) is used as an attack skill
	dieter_ash_attack = { homuntype = 51, skills = DIETER_SKILLS, mobs = single, minAttacks = 0,
		set = { UseDieterAshAsAttack = 1 },
		expect = { "Lava Slide", "Volcanic Ash" } },
	dieter_ash_attack_off = { homuntype = 51, skills = DIETER_SKILLS, mobs = single, minAttacks = 0,
		set = { UseDieterAshAsAttack = 0 },
		checks = { ["Volcanic Ash stays a debuff-only skill when the option is off"] = function()
			for _, c in ipairs(HarnessCasts) do if c.name == "Volcanic Ash" then return false end end
			return true
		end } },
	-- stay away from the owner (instances with an ungeared owner)
	stay_away = { homuntype = 51, skills = DIETER_SKILLS, mobs = {}, minAttacks = 0, ticks = 300,
		set = { StayAwayDistance = 6 },
		checks = { ["parks about 6 cells from the owner"] = function()
			local h, o = HarnessMob(2001), HarnessMob(2000001)
			local d = math.max(math.abs(h.x - o.x), math.abs(h.y - o.y))
			return d >= 5 and d <= 7
		end } },
	stay_away_owner_walks = { homuntype = 51, skills = DIETER_SKILLS, mobs = {}, minAttacks = 0, ticks = 300, reloadAt = 150,
		set = { StayAwayDistance = 6 },
		afterReload = function() local o = HarnessMob(2000001); o.x = o.x + 3 end,
		checks = { ["moves further away, never toward the owner who walked closer"] = function()
			local h, o = HarnessMob(2001), HarnessMob(2000001)
			return h.x >= 106 and o.x >= 103
		end } },
	stay_away_off = { homuntype = 51, skills = DIETER_SKILLS, mobs = {}, minAttacks = 0, ticks = 300,
		checks = { ["follows closely when the option is off"] = function()
			local h, o = HarnessMob(2001), HarnessMob(2000001)
			return math.max(math.abs(h.x - o.x), math.abs(h.y - o.y)) <= 5		end } },
	stay_away_hold = { homuntype = 51, skills = DIETER_SKILLS, mobs = {}, minAttacks = 0, ticks = 300,
		set = { StayAwayDistance = 6, StayAwayHold = 1 },
		checks = { ["a parked spot is kept and the homunculus is back near it"] = function()
			local h, o = HarnessMob(2001), HarnessMob(2000001)
			local d = math.max(math.abs(h.x - o.x), math.abs(h.y - o.y))
			return StayAwayParkX ~= 0 and d >= 5 and d <= 7
		end } },
	-- MVPs: Baphomet (1039) is a passive MVP here; BossAggro 1 alone leaves it alone
	mvp_default = { homuntype = 51, skills = DIETER_SKILLS, mobs = { { 103, 100, 1039 } }, passive = true, minAttacks = 0,
		checks = { ["an MVP is only reacted to by default"] = function() return (HarnessMob(2001).attacks or 0) == 0 end } },
	mvp_attack = { homuntype = 51, skills = DIETER_SKILLS, mobs = { { 103, 100, 1039 } }, passive = true, minAttacks = 1,
		set = { AttackMVPs = 1 } },
	mvp_only = { homuntype = 51, skills = DIETER_SKILLS, mobs = { { 103, 100, 1002 }, { 103, 101, 1039 } }, passive = true, minAttacks = 1,
		set = { AttackMVPs = 1, AttackOnlyMVPs = 2 },
		checks = { ["only the MVP is attacked"] = function()
			return (HarnessMob(60001).hitsTaken or 0) == 0 and (HarnessMob(60002).hitsTaken or 0) > 0
		end } },
	-- per-type preset (Types/Dieter.lua): AutoMobCount 1 lets Dieter use his area skills on one monster
	dieter_type_preset = { homuntype = 51, skills = DIETER_SKILLS, mobs = single, minAttacks = 0,
		checks = {
			["Types/Dieter.lua is applied over the global config"] = function()
				return TypeConfigApplied == "Dieter" and AutoMobCount == 1
			end,
		} },
	dieter_type_preset_global = { homuntype = 51, skills = DIETER_SKILLS, mobs = single, minAttacks = 0,
		set = { AutoMobCount = 2 },
		checks = { ["a scenario override stays above the type preset"] = function() return AutoMobCount == 2 end } },
	type_config_loader = { homuntype = 48, skills = EIRA_SKILLS, mobs = single,
		checks = {
			["a type without overrides keeps the global value"] = function()
				return TypeConfigApplied == "Eira" and AutoMobCount == 2
			end,
			["type names cover regular homunculi and Homunculus S"] = function()
				local saved = MyHomunType
				local names = {}
				for _, id in ipairs({ 1, 2, 3, 4, 5, 8, 9, 16, 48, 49, 50, 51, 52, 0, 99 }) do
					MyHomunType = id
					names[#names + 1] = tostring(GetHomunTypeName())
				end
				MyHomunType = saved
				return table.concat(names, ",") == "Lif,Amistr,Filir,Vanilmirth,Lif,Vanilmirth,Lif,Vanilmirth,Eira,Bayeri,Sera,Dieter,Eleanor,nil,nil"
			end,
			["a type file overrides globals and a broken file is reported without crashing"] = function()
				local path = ConfigPath .. "Types/Eira.lua"
				local f = assert(io.open(path, "w"))
				f:write("AutoMobCount = 7\n")
				f:close()
				local applied = ApplyTypeConfig(MyID)
				local overridden = AutoMobCount == 7
				f = assert(io.open(path, "w"))
				f:write("AutoMobCount = = 3\n")
				f:close()
				local broken = ApplyTypeConfig(MyID)
				os.remove(path)
				local missing = ApplyTypeConfig(MyID)
				return overridden and applied:find("Eira.lua", 1, true) and broken:find("error", 1, true) and missing == ""
			end,
		} },

	sera = { homuntype = 50, skills = SERA_SKILLS, mobs = cluster,
		expect = { "Needle of Paralyze", "Poison Mist", "Pain Killer" } },
	-- regression: Toxin Lv1-4 has range 1, so its learned level can't be probed; the old check
	-- reported Lv4 and the AI spammed refused casts ("Skill failed") forever
	sera_toxin_low = { homuntype = 50, mobs = cluster, maxRefused = 4,
		skills = { "MH_SUMMON_LEGION", "MH_NEEDLE_OF_PARALYZE", "MH_POISON_MIST", "MH_PAIN_KILLER",
			"MH_TOXIN_OF_MANDARA:2", "MH_NEEDLE_STINGER" },
		set = { UseSeraToxinOfMandara = 1, SeraToxinOfMandaraLevel = 10, UseSeraParalyze = 0 },
		expect = { "Toxin Of Mandara" },
		checks = {
			["Toxin settles on the learned level"] = function() return LearnedSkill[MH_TOXIN_OF_MANDARA].cap == 2 end,
		} },
	-- after a map change the saved level is used right away: no refused casts
	sera_toxin_reload = { homuntype = 50, mobs = cluster, maxRefused = 4, reloadAt = 200,
		skills = { "MH_SUMMON_LEGION", "MH_POISON_MIST", "MH_PAIN_KILLER", "MH_TOXIN_OF_MANDARA:2", "MH_NEEDLE_STINGER" },
		set = { UseSeraToxinOfMandara = 1, SeraToxinOfMandaraLevel = 10, UseSeraParalyze = 0 },
		expect = { "Toxin Of Mandara" },
		checks = {
			["no refused casts after reload"] = function() return HarnessRefusedSince(1000 + 199 * 100) == 0 end,
			["Toxin still Lv2"] = function() return LearnedSkill[MH_TOXIN_OF_MANDARA].cap == 2 end,
		} },
	-- the player levelled Toxin between sessions: the periodic level-up try picks it up
	sera_toxin_levelup = { homuntype = 50, mobs = cluster, maxRefused = 5, reloadAt = 200,
		skills = { "MH_SUMMON_LEGION", "MH_POISON_MIST", "MH_PAIN_KILLER", "MH_TOXIN_OF_MANDARA:2", "MH_NEEDLE_STINGER" },
		set = { UseSeraToxinOfMandara = 1, SeraToxinOfMandaraLevel = 10, UseSeraParalyze = 0,
			LEARNED_SKILL_RECHECK_SECONDS = 0 },
		afterReload = function(known) known[MH_TOXIN_OF_MANDARA] = 3 end,
		expect = { "Toxin Of Mandara" },
		checks = {
			["Toxin raised to Lv3"] = function() return LearnedSkill[MH_TOXIN_OF_MANDARA].cap == 3 end,
		} },
	sera_s = { homuntype = 50, skills = SERA_SKILLS, mobs = cluster,
		set = { UseSeraToxinOfMandara = 1, UseSeraNeedleStinger = 1, UseSeraParalyze = 0 },
		expect = { "Toxin Of Mandara", "Needle Stinger" },
		checks = {
			["official Toxin is caster-centered"] = function()
				return GetSkillInfo(MH_TOXIN_OF_MANDARA, 7) == 0 and SkillAOEInfo[MH_TOXIN_OF_MANDARA][2] == 1
			end,
			["official Sonic Claw reuse is 1000 ms, range 1"] = function()
				return GetSkillInfo(MH_SONIC_CLAW, 9, 5) == 1000 and GetSkillInfo(MH_SONIC_CLAW, 2, 5) == 1
					and SkillSphereCost[MH_CBC] == 2
			end,
			["official Lava Slide AoE is 7x7"] = function() return GetSkillAoESize(MH_LAVA_SLIDE, 1) == 7 end,
		} },
	sera_s_private = { homuntype = 50, skills = SERA_SKILLS, mobs = cluster, private = true,
		set = { UseSeraToxinOfMandara = 1, UseSeraNeedleStinger = 1, UseSeraParalyze = 0 },
		expect = { "Toxin Of Mandara", "Needle Stinger" },
		checks = {
			["private Toxin is target-centered, range 2"] = function()
				return GetSkillInfo(MH_TOXIN_OF_MANDARA, 7) == 1 and SkillAOEInfo[MH_TOXIN_OF_MANDARA][2] == 0
					and GetSkillInfo(MH_TOXIN_OF_MANDARA, 2, 10) == 2
			end,
			["private Sonic Claw range 3, CBC 1 sphere"] = function()
				return GetSkillInfo(MH_SONIC_CLAW, 2, 5) == 3 and SkillSphereCost[MH_CBC] == 1
			end,
			["private summon ID range"] = function() return MagicNumber == 110000000 end,
		} },
	sera_cast_protection = { homuntype = 50, skills = SERA_SKILLS, mobs = cluster, private = true,
		set = { UseSeraToxinOfMandara = 1, UseSeraNeedleStinger = 1, UseSeraParalyze = 0 },
		checks = {
			["casting blocks automatic commands and early cancellation is not success"] = function()
				local realGetV, realGetTick = GetV, GetTick
				local realAttack, realMove, realDoSkill = Attack, Move, DoSkill
				local realLog = logappend
				local motion, clock, commands = MOTION_CASTING, realGetTick(), 0
				local broken = false
				GetV = function(kind, id, ...)
					if id == MyID and kind == V_MOTION then return motion end
					if id == MyID and kind == V_SP then return 1000 end
					return realGetV(kind, id, ...)
				end
				GetTick = function() return clock end
				Attack = function(...) commands = commands + 1 end
				Move = function(...) commands = commands + 1 end
				DoSkill = function(...) commands = commands + 1 end
				logappend = function(category, message)
					if message:find("cast was broken", 1, true) then broken = true end
				end
				CastSkill, CastSkillLevel, CastSkillMode = MH_TOXIN_OF_MANDARA, 10, 0
				CastSkillTime, CastSkillState = clock, 0
				CastSkillSP = GetV(V_SP, MyID)
				MyLastSP, RegenTick[1] = CastSkillSP, 0
				motion = MOTION_STAND
				AI(MyID)
				assert(commands == 0 and CastSkill ~= 0, "AI cancelled a cast before its motion was visible")
				motion = MOTION_CASTING
				clock = clock + 100
				AI(MyID)
				assert(commands == 0 and CastSkillState == 1, "AI issued commands while casting")
				motion = MOTION_STAND
				clock = clock + 100
				AI(MyID)
				clock = clock + 100
				AI(MyID)
				assert(broken and CastSkill == 0, "early cast cancellation was not reported as broken")
				GetV, GetTick = realGetV, realGetTick
				Attack, Move, DoSkill = realAttack, realMove, realDoSkill
				logappend = realLog
				return true
			end,
		} },

	sera_interrupt_backoff = { homuntype = 50, skills = SERA_SKILLS, mobs = cluster, private = true,
		set = { UseSeraToxinOfMandara = 1, UseSeraNeedleStinger = 1, CastInterruptLimit = 3, CastInterruptPause = 5000 },
		checks = {
			["watcher counts only observed interrupted casts with a valid target"] = function()
				local realGetV, realGetTick = GetV, GetTick
				local realSight, realRange = IsOutOfSight, IsInAttackSight
				local realAttack, realMove, realDoSkill = Attack, Move, DoSkill
				local realRecord = RecordOffensiveCastResult
				local target, motion, dead, inRange = 110000001, MOTION_STAND, false, true
				local clock, counted = realGetTick() + 100, 0
				GetTick = function() return clock end
				GetV = function(kind, id, ...)
					if id == MyID and kind == V_MOTION then return motion end
					if id == target and kind == V_MOTION then return dead and MOTION_DEAD or MOTION_STAND end
					if id == MyID and kind == V_SP then return 1000 end
					return realGetV(kind, id, ...)
				end
				IsOutOfSight = function(id, enemy)
					if enemy == target then return false end
					return realSight(id, enemy)
				end
				IsInAttackSight = function(id, enemy, ...)
					if enemy == target then return inRange end
					return realRange(id, enemy, ...)
				end
				Attack, Move, DoSkill = function() end, function() end, function() end
				RecordOffensiveCastResult = function(skill, level, success, interrupted)
					if interrupted then counted = counted + 1 end
				end
				local function interrupt(observed)
					CastSkill, CastSkillLevel, CastSkillMode = MH_TOXIN_OF_MANDARA, 10, 0
					CastSkillTime, CastSkillState, CastSkillEnemy = clock, 0, target
					CastSkillSP = GetV(V_SP, MyID)
					MyLastSP, RegenTick[1] = CastSkillSP, 0
					motion = observed and MOTION_CASTING or MOTION_STAND
					AI(MyID)
					motion = MOTION_DAMAGE
					clock = clock + 100
					AI(MyID)
					motion = MOTION_STAND
					clock = clock + 100
					AI(MyID)
					clock = clock + 100
				end
				interrupt(true)
				assert(counted == 1, "observed damage interruption was not counted")
				dead = true
				interrupt(true)
				dead, inRange = false, false
				interrupt(true)
				inRange = true
				interrupt(false)
				assert(counted == 1, "dead, out-of-range or unobserved cast counted as interrupted")
				CastInterruptUnconfirmed = 1
				for i = 1, 3 do
					interrupt(false)
					clock = clock + 1200
					AI(MyID)
				end
				assert(counted == 4, "opt-in did not count failures with hidden casting and long AI gaps")
				CastInterruptUnconfirmed = 0
				CastSkill = 0
				GetV, GetTick = realGetV, realGetTick
				IsOutOfSight, IsInAttackSight = realSight, realRange
				Attack, Move, DoSkill = realAttack, realMove, realDoSkill
				RecordOffensiveCastResult = realRecord
				return true
			end,
			["per-skill backoff respects threshold, expiry, success, exclusions and disable"] = function()
				local realGetTick = GetTick
				local clock = realGetTick() + 100000
				GetTick = function() return clock end
				local toxin, stinger = MH_TOXIN_OF_MANDARA, MH_NEEDLE_STINGER
				AutoSkillCooldown[toxin], AutoSkillCooldown[stinger] = 0, 0
				GetTargetedSkills(MyID)
				for i = 1, 2 do RecordOffensiveCastResult(toxin, 10, false, true) end
				assert(IsSkillReady(toxin), "paused before threshold")
				RecordOffensiveCastResult(toxin, 10, true, false)
				for i = 1, 2 do RecordOffensiveCastResult(toxin, 10, false, true) end
				assert(IsSkillReady(toxin), "success did not reset interruptions")
				RecordOffensiveCastResult(toxin, 10, false, false)
				assert(IsSkillReady(toxin), "unconfirmed refusal triggered backoff")
				RecordOffensiveCastResult(toxin, 10, false, true)
				assert(not IsSkillReady(toxin) and IsSkillReady(stinger), "pause affected the wrong skills")
				local skill = GetNewMobSkill(MyID)
				assert(skill == 0, "paused Toxin remained selectable")
				assert(GetNewSAtkSkill(MyID) == stinger, "fallback attack unavailable")
				clock = clock + 4999
				assert(not IsSkillReady(toxin), "pause ended early")
				clock = clock + 1
				assert(IsSkillReady(toxin) and GetNewMobSkill(MyID) == toxin, "pause did not expire")
				for i = 1, 3 do RecordOffensiveCastResult(MH_PAIN_KILLER, 10, false, true) end
				assert(not IsOffensiveCastPaused(MH_PAIN_KILLER), "buff entered backoff")
				for i = 1, 3 do RecordOffensiveCastResult(MH_CBC, 5, false, true) end
				assert(not IsOffensiveCastPaused(MH_CBC), "combo entered backoff")
				for i = 1, 3 do RecordOffensiveCastResult(MH_TINDER_BREAKER, 5, false, true) end
				assert(not IsOffensiveCastPaused(MH_TINDER_BREAKER), "combo starter entered backoff")
				for i = 1, 3 do RecordOffensiveCastResult(toxin, 10, false, true) end
				CastInterruptLimit = 0
				assert(IsSkillReady(toxin), "disable did not bypass backoff")
				CastInterruptLimit = 3
				clock = clock + 5000
				GetTick = realGetTick
				return true
			end,
		} },

	eira = { homuntype = 48, skills = EIRA_SKILLS, mobs = cluster,
		expect = { "Eraser Cutter", "Xeno Slasher" } },
	eira_vanil_caprice = { homuntype = 48,
		skills = { "MH_LIGHT_OF_REGENE", "MH_OVERED_BOOST", "MH_ERASER_CUTTER", "MH_XENO_SLASHER",
			"MH_SILENT_BREEZE", "MH_TWISTER_CUTTER", "MH_ABSOLUTE_ZEPHYR", "HVAN_CAPRICE" },
		mobs = single, private = true,
		set = { UseHomunSSkillAttack = 0, UseEiraEraseCutter = 0 },
		expect = { "Caprice" },
		checks = { ["Vanilmirth base is detected from inherited Caprice"] = function()
			return DetectedOldHomunType == VANILMIRTH
		end } },
	eira_vanil_caprice_disabled = { homuntype = 48,
		skills = { "MH_LIGHT_OF_REGENE", "MH_OVERED_BOOST", "MH_ERASER_CUTTER", "MH_XENO_SLASHER",
			"MH_SILENT_BREEZE", "MH_TWISTER_CUTTER", "MH_ABSOLUTE_ZEPHYR", "HVAN_CAPRICE" },
		mobs = single, private = true,
		set = { UseHomunSSkillAttack = 0, UseEiraEraseCutter = 0, UseVanilCaprice = 0 },
		forbid = { "Caprice" },
		checks = { ["Vanilmirth base remains detected when Caprice is disabled"] = function()
			return DetectedOldHomunType == VANILMIRTH
		end } },
	homun_base_type = { homuntype = 48, skills = EIRA_SKILLS, mobs = single,
		checks = {
			["regular homunculus ids map to their base type"] = function()
				local saved = MyHomunType
				local expected = { LIF, AMISTR, FILIR, VANILMIRTH }
				local ok = true
				for id = 1, 16 do
					MyHomunType = id
					ok = ok and GetHomunBaseType(MyID) == expected[(id - 1) % 4 + 1]
				end
				MyHomunType = saved
				return ok
			end,
			["unknown types match no base type instead of Vanilmirth"] = function()
				local saved = MyHomunType
				MyHomunType = 0
				local zero = GetHomunBaseType(MyID)
				MyHomunType = nil
				local nilType = GetHomunBaseType(MyID)
				MyHomunType = saved
				return zero == 0 and nilType == 0
			end,
			["Homunculus S falls back to OldHomunType, then retries and detects later"] = function()
				local saved = { MyHomunType, DetectedOldHomunType, NextHomunTypeProbe, OldHomunType, GetV, GetTick }
				local clock, learned, probes = 1000, false, 0
				GetTick = function() return clock end
				GetV = function(v, id, skill, ...)
					if v == V_SKILLATTACKRANGE then
						probes = probes + 1
						if learned and skill == HAMI_DEFENCE then return 0 end
						return 1
					end
					return saved[5](v, id, skill, ...)
				end
				MyHomunType, DetectedOldHomunType, NextHomunTypeProbe, OldHomunType = EIRA, nil, 0, FILIR
				local first = GetHomunBaseType(MyID)
				local afterFirst = probes
				GetHomunBaseType(MyID)
				local throttled = probes == afterFirst
				learned = true
				clock = clock + 5000
				local second = GetHomunBaseType(MyID)
				local cached = DetectedOldHomunType == AMISTR
				local before = probes
				GetHomunBaseType(MyID)
				local noReprobe = probes == before
				MyHomunType, DetectedOldHomunType, NextHomunTypeProbe, OldHomunType, GetV, GetTick = unpack(saved, 1, 6)
				return first == FILIR and afterFirst == 4 and throttled and second == AMISTR and cached and noReprobe
			end,
			["an invalid OldHomunType config yields no base type"] = function()
				local saved = { MyHomunType, DetectedOldHomunType, NextHomunTypeProbe, OldHomunType }
				MyHomunType, DetectedOldHomunType, NextHomunTypeProbe, OldHomunType = EIRA, nil, 0, 9
				local result = GetHomunBaseType(MyID)
				MyHomunType, DetectedOldHomunType, NextHomunTypeProbe, OldHomunType = unpack(saved, 1, 4)
				return result == 0
			end,
		} },
	eira_s = { homuntype = 48, skills = EIRA_SKILLS, mobs = cluster, private = true,
		set = { UseEiraTwisterCutter = 1, UseEiraAbsoluteZephyr = 1 },
		expect = { "Absolute Zephyr" } },
	-- skill picking by SkillDamage score: Twister Cutter beats Eraser Cutter on a neutral target...
	eira_pick_neutral = { homuntype = 48, skills = EIRA_SKILLS, mobs = single, private = true,
		set = { UseEiraTwisterCutter = 1 },
		expect = { "Twister Cutter" } },
	-- ...but not on Earth 1, which takes 90% from Wind
	eira_pick_earth = { homuntype = 48, skills = EIRA_SKILLS, mobs = single, private = true,
		set = { UseEiraTwisterCutter = 1 },
		afterLoad = function()
			local info = {}
			for i, v in ipairs(MobInfo[1002]) do info[i] = v end
			info[2], info[3] = 2, 1
			MobInfo[1002] = info
		end,
		expect = { "Eraser Cutter" }, forbid = { "Twister Cutter" } },
	-- low SP: compared by damage per SP, so the cheap Eraser Cutter wins
	eira_pick_low_sp = { homuntype = 48, skills = EIRA_SKILLS, mobs = single, private = true,
		set = { UseEiraTwisterCutter = 1 },
		afterLoad = function() SkillPickLowSPPercent = 101 end,
		expect = { "Eraser Cutter" }, forbid = { "Twister Cutter" } },

	-- a pack is worth her AoE: SP is saved for The One Fighter Rises instead of being spent on combo chains
	eleanor_pack_aoe = { homuntype = 52, skills = ELEANOR_SKILLS, mobs = cluster, ticks = 1800, minAttacks = 0,
		forbid = { "Sonic Claw" },
		checks = { ["The One Fighter Rises is cast at least 10 times in 180 s"] = function()
			local n = 0
			for _, c in ipairs(HarnessCasts) do if c.name == "The One Fighter Rises" then n = n + 1 end end
			return n >= 10
		end } },
	-- a lone target only gets The One Fighter Rises when its DEF makes the combos too weak
	eleanor_lone_low_def = { homuntype = 52, skills = ELEANOR_SKILLS, mobs = single,
		set = { UseEleanorTheOneFighterRises = 1, AutoMobCount = 2 },
		forbid = { "The One Fighter Rises" }, expect = { "Sonic Claw" } },
	eleanor_lone_high_def = { homuntype = 52, skills = ELEANOR_SKILLS, mobs = single,
		set = { UseEleanorTheOneFighterRises = 1, AutoMobCount = 2 },
		afterLoad = function()
			local info = {}
			for i, v in ipairs(MobInfo[1002]) do info[i] = v end
			info[7] = 400
			MobInfo[1002] = info
		end,
		expect = { "The One Fighter Rises" } },
	eleanor = { homuntype = 52, skills = ELEANOR_SKILLS, mobs = single,
		set = { AutoComboMode = 0, AutoMobCount = 1 },
		afterLoad = function() ELEANOR_BLAZING_MIN_SPHERES = 1 end,
		expect = { "Sonic Claw", "Blazing And Furious", "The One Fighter Rises" },
		checks = {
			["grapple skills obey their individual config switches"] = function()
				local previous = {
					mode = EleanorMode,
					spheres = MySpheres,
					comboSCTimeout = ComboSCTimeout,
					comboSVTimeout = ComboSVTimeout,
					cbc = UseEleanorCBC,
					eqc = UseEleanorEQC,
					tinderBreaker = UseEleanorTinderBreaker,
				}
				-- a chain in progress (the timeouts are in the future) only offers its follow-up
				local function comboInProgress()
					ComboSCTimeout = GetTick() + 1000
					ComboSVTimeout = GetTick() + 1000
				end
				local function comboExpired()
					ComboSCTimeout = GetTick() - 1
					ComboSVTimeout = GetTick() - 1
				end

				EleanorMode = GRAPPLING_MODE
				MySpheres = AutoComboSpheres
				comboInProgress()

				UseEleanorCBC = 0
				UseEleanorEQC = 1
				UseEleanorTinderBreaker = 0
				local eqc = GetGrappleSkill(MyID)

				UseEleanorCBC = 1
				UseEleanorEQC = 0
				local cbc = GetGrappleSkill(MyID)

				-- Tinder Breaker must not restart a running chain: that reset ComboFollowAt and
				-- the chain never reached CBC/EQC
				UseEleanorCBC = 0
				UseEleanorEQC = 0
				UseEleanorTinderBreaker = 1
				local duringCombo = GetGrappleSkill(MyID)

				-- with the chain over, the same switches start a new one
				comboExpired()
				local tinderBreaker = GetGrappleSkill(MyID)

				UseEleanorTinderBreaker = 0
				local disabled = GetGrappleSkill(MyID)

				EleanorMode = previous.mode
				MySpheres = previous.spheres
				ComboSCTimeout = previous.comboSCTimeout
				ComboSVTimeout = previous.comboSVTimeout
				UseEleanorCBC = previous.cbc
				UseEleanorEQC = previous.eqc
				UseEleanorTinderBreaker = previous.tinderBreaker

				return eqc == MH_EQC and cbc == MH_CBC and duringCombo == 0
					and tinderBreaker == MH_TINDER_BREAKER and disabled == 0
			end,
		} },
	eleanor_manual_style_recovery = { homuntype = 52, skills = ELEANOR_SKILLS, mobs = single,
		tactics = { [0] = { [7] = 3 } },
		maxRefused = 1,
		set = { AutoComboMode = 2, AutoComboSpheres = 1, AutoMobCount = 1, EleanorDoNotSwitchMode = 1,
			UseEleanorBlazingAndFurious = 0, UseEleanorTheOneFighterRises = 0 },
		afterLoad = function()
			local realAI = AI
			local changedStyle = false
			AI = function(id)
				if DoneInit ~= 0 and not changedStyle and CastSkill == 0 then
					changedStyle = true
					HarnessServer.style = "grappling"
					HarnessServer.spheres = 10
					MySpheres = 10
				end
				return realAI(id)
			end
		end,
		expect = { "Tinder Breaker", "Continuous Brandishing Combo" },
		forbid = { "Eternal Quickening Combo" },
		checks = {
			["a refused fighting starter resyncs a direct manual style change"] = function()
				local refusedSonic = false
				for _, cast in ipairs(HarnessCasts) do
					if cast.skill == MH_SONIC_CRAW and cast.refused then refusedSonic = true end
				end
				return refusedSonic and HarnessServer.style == "grappling" and EleanorMode == GRAPPLING_MODE
			end,
			["refused starters never change the tracked style"] = function()
				local previousMode, previousPending, previousTick = EleanorMode, EleanorModeResyncPending, EleanorModeResyncTick
				local previousSkill, previousEnemy = EleanorModeResyncSkill, EleanorModeResyncEnemy
				EleanorMode = FIGHTING_MODE
				EleanorModeResyncPending = 0
				EleanorModeResyncTick = 0
				local first = TryEleanorModeResync(MH_SONIC_CRAW)
				local second = TryEleanorModeResync(MH_TINDER_BREAKER)
				local passed = first and not second and EleanorMode == FIGHTING_MODE
					and EleanorModeResyncPending == 0
				EleanorMode, EleanorModeResyncPending, EleanorModeResyncTick = previousMode, previousPending, previousTick
				EleanorModeResyncSkill, EleanorModeResyncEnemy = previousSkill, previousEnemy
				return passed
			end,
			["a later manual switch back can resync again after the retry window"] = function()
				local previousMode, previousPending, previousTick = EleanorMode, EleanorModeResyncPending, EleanorModeResyncTick
				local previousSkill, previousEnemy = EleanorModeResyncSkill, EleanorModeResyncEnemy
				EleanorMode = GRAPPLING_MODE
				EleanorModeResyncPending = 0
				EleanorModeResyncTick = GetTick() - ELEANOR_RESYNC_RETRY_MS
				local again = TryEleanorModeResync(MH_TINDER_BREAKER)
				local passed = again and EleanorMode == GRAPPLING_MODE and EleanorModeResyncSkill == MH_SONIC_CRAW
				EleanorMode, EleanorModeResyncPending, EleanorModeResyncTick = previousMode, previousPending, previousTick
				EleanorModeResyncSkill, EleanorModeResyncEnemy = previousSkill, previousEnemy
				return passed
			end,
			["an accepted grapple starter clears the resync lock"] = function()
				return EleanorModeResyncPending == 0
			end,
			["style probes cancel on target changes and cannot retry immediately"] = function()
				local names = { "EleanorMode", "EleanorModeResyncPending", "EleanorModeResyncTick",
					"EleanorModeResyncSkill", "EleanorModeResyncEnemy", "CastSkillEnemy" }
				local saved = {}
				for _, name in ipairs(names) do saved[name] = _G[name] end
				EleanorMode, EleanorModeResyncPending, EleanorModeResyncTick = FIGHTING_MODE, 0, 0
				CastSkillEnemy = MyEnemy + 1
				local queued = TryEleanorModeResync(MH_SONIC_CRAW)
				local skill = GetEleanorStyleProbe()
				local retried = TryEleanorModeResync(MH_SONIC_CRAW)
				local passed = queued and skill == 0 and EleanorModeResyncPending == 0
					and not retried and EleanorMode == FIGHTING_MODE
				for _, name in ipairs(names) do _G[name] = saved[name] end
				return passed
			end,
		} },
	eleanor_refused_starters_keep_style = { homuntype = 52, skills = ELEANOR_SKILLS, mobs = single,
		private = true, passive = true, maxRefused = 100,
		set = { AutoComboMode = 2, AutoComboSpheres = 1, AutoMobCount = 1,
			UseEleanorBlazingAndFurious = 0, UseEleanorTheOneFighterRises = 0 },
		afterLoad = function()
			local realSkillObject = SkillObject
			SkillObject = function(id, level, skill, target)
				if skill == MH_SONIC_CRAW or skill == MH_TINDER_BREAKER then
					HarnessServer.spheres = 0
				end
				return realSkillObject(id, level, skill, target)
			end
		end,
		forbid = { "Style Change", "Continuous Brandishing Combo", "Eternal Quickening Combo" },
		checks = {
			["missing real spheres cannot produce a style/failsafe loop"] = function()
				local refused = 0
				for _, cast in ipairs(HarnessCasts) do
					if cast.refused then refused = refused + 1 end
				end
				return refused >= 2 and EleanorMode == FIGHTING_MODE and HarnessServer.style == "fighting"
			end,
		} },
	eleanor_resurrection = { homuntype = 52, skills = ELEANOR_SKILLS, mobs = single,
		private = true, passive = true,
		set = { AutoComboMode = 2, AutoComboSpheres = 3,
			UseEleanorBlazingAndFurious = 0, UseEleanorTheOneFighterRises = 0 },
		afterLoad = function()
			local realAI, realGetV = AI, GetV
			local died, revived = false, false
			AI = function(id)
				if DoneInit ~= 0 and GetTick() >= 5000 and not died then
					died = true
					CastSkill, CastSkillLevel, CastSkillMode = MH_STYLE_CHANGE, 1, 8
					ComboSCTimeout, ComboSVTimeout = GetTick() + 2000, GetTick() + 2000
					MySpheres, EleanorMode = 10, GRAPPLING_MODE
					GetV = function(v, actor)
						if actor == id and v == V_HP then return 0 end
						return realGetV(v, actor)
					end
					realAI(id)
					GetV = realGetV
					assert(EleanorWasDead == 1 and CastSkill == 0 and MySpheres == 0
						and ComboSCTimeout == 0 and ComboSVTimeout == 0, "death kept stale combat state")
					return
				end
				if died and not revived then
					revived = true
					HarnessServer.style, HarnessServer.spheres = "fighting", 0
				end
				return realAI(id)
			end
		end,
		expect = { "Sonic Claw" },
		forbid = { "Style Change", "Tinder Breaker" },
		checks = {
			["revival rebuilds spheres without stale style/cast/combos"] = function()
				return EleanorWasDead == 0 and EleanorMode == FIGHTING_MODE
					and HarnessServer.style == "fighting"
			end,
			["configured starters choose a deterministic preferred style"] = function()
				local sonic, tinder = UseEleanorSonicClaw, UseEleanorTinderBreaker
				UseEleanorSonicClaw, UseEleanorTinderBreaker = 1, 1
				local both = GetEleanorPreferredStyle() == FIGHTING_MODE
				UseEleanorTinderBreaker = 0
				local fighting = GetEleanorPreferredStyle() == FIGHTING_MODE
				UseEleanorSonicClaw, UseEleanorTinderBreaker = 0, 1
				local grappling = GetEleanorPreferredStyle() == GRAPPLING_MODE
				UseEleanorTinderBreaker = 0
				local disabled = GetEleanorPreferredStyle() == nil
				UseEleanorSonicClaw, UseEleanorTinderBreaker = sonic, tinder
				return both and fighting and grappling and disabled
			end,
			["disabled combos do not make AoE-only settings prefer grappling"] = function()
				local names = { "UseEleanorSonicClaw", "UseEleanorTinderBreaker",
					"AutoComboMode", "Berserk_ComboAlways", "UseEleanorBlazingAndFurious",
					"UseEleanorTheOneFighterRises" }
				local saved = {}
				for _, name in ipairs(names) do saved[name] = _G[name] end
				UseEleanorSonicClaw, UseEleanorTinderBreaker = 0, 1
				AutoComboMode, Berserk_ComboAlways = 0, 0
				UseEleanorBlazingAndFurious, UseEleanorTheOneFighterRises = 1, 0
				local blazing = GetEleanorPreferredStyle() == FIGHTING_MODE
				UseEleanorBlazingAndFurious, UseEleanorTheOneFighterRises = 0, 1
				local fighter = GetEleanorPreferredStyle() == FIGHTING_MODE
				UseEleanorTheOneFighterRises = 0
				local disabled = GetEleanorPreferredStyle() == nil
				Berserk_ComboAlways = 1
				local berserk = GetEleanorPreferredStyle() == GRAPPLING_MODE
				for _, name in ipairs(names) do _G[name] = saved[name] end
				return blazing and fighter and disabled and berserk
			end,
		} },
	eleanor_grapple_only_startup = { homuntype = 52, skills = ELEANOR_SKILLS, mobs = single,
		private = true, passive = true,
		set = { AutoComboMode = 2, UseEleanorSonicClaw = 0, UseEleanorTinderBreaker = 1,
			UseEleanorBlazingAndFurious = 0, UseEleanorTheOneFighterRises = 0 },
		expect = { "Style Change" }, forbid = { "Sonic Claw" },
		checks = {
			["grapple-only setup starts and stays in grappling"] = function()
				return EleanorMode == GRAPPLING_MODE and HarnessServer.style == "grappling"
			end,
		} },
	-- Grappling without spheres while nothing hits her (the owner tanks): she can't start Tinder
	-- Breaker and would never gain spheres, so she switches back to fighting style
	eleanor_grapple_no_spheres = { homuntype = 52, skills = ELEANOR_SKILLS, mobs = single,
		private = true, passive = true, startStyle = "grappling",
		set = { AutoComboMode = 2, AutoComboSpheres = 3, AutoMobCount = 1,
			UseEleanorBlazingAndFurious = 0, UseEleanorTheOneFighterRises = 0 },
		expect = { "Style Change", "Sonic Claw" },
		checks = {
			["she ends in fighting style on both sides"] = function()
				return HarnessServer.style == "fighting" and EleanorMode == FIGHTING_MODE
			end,
		} },
	-- UseEleanorSonicClaw=0 must also stop the grapple fallback: it used to cast Sonic Claw to
	-- recover spheres and switched her to fighting style against the preset
	eleanor_sonic_claw_disabled = { homuntype = 52, skills = ELEANOR_SKILLS, mobs = single,
		tactics = { [0] = { [7] = 6 } },
		set = { AutoComboMode = 0, UseEleanorSonicClaw = 0 },
		forbid = { "Sonic Claw" } },
	eleanor_aoe_single = { homuntype = 52, skills = ELEANOR_SKILLS, mobs = single,
		set = { AutoMobCount = 2, AutoComboMode = 0, UseEleanorBlazingAndFurious = 1,
			UseEleanorTheOneFighterRises = 1, UseEleanorSonicClaw = 0 },
		forbid = { "Blazing And Furious", "The One Fighter Rises" } },
	eleanor_aoe_pack = { homuntype = 52, skills = ELEANOR_SKILLS, mobs = cluster,
		set = { AutoMobCount = 2, AutoComboMode = 0, UseEleanorBlazingAndFurious = 1,
			UseEleanorTheOneFighterRises = 1, UseEleanorSonicClaw = 0 },
		expect = { "Blazing And Furious", "The One Fighter Rises" } },
	eleanor_aoe_target_centered = { homuntype = 52, skills = ELEANOR_SKILLS,
		mobs = { {103,100}, {106,100} },
		set = { AutoMobCount = 2, AutoComboMode = 0, UseEleanorBlazingAndFurious = 1,
			UseEleanorTheOneFighterRises = 1, UseEleanorSonicClaw = 0 },
		expect = { "Blazing And Furious" },
		checks = {
			["Blazing is selected when only its target-centered splash reaches the pack"] = function()
				local blazing, fighter
				for _, cast in ipairs(HarnessCasts) do
					if cast.ok and cast.skill == MH_BLAZING_AND_FURIOUS and not blazing then
						blazing = cast.t
					elseif cast.ok and cast.skill == MH_THE_ONE_FIGHTER_RISES and not fighter then
						fighter = cast.t
					end
				end
				return blazing ~= nil and (fighter == nil or blazing < fighter)
			end,
		} },

	-- many monsters on screen: must keep fighting and not error out
	crowd_bayeri = { homuntype = 49, skills = BAYERI_SKILLS, mobs = crowd, expect = { "Heilige Stange" } },
	crowd_sera = { homuntype = 50, skills = SERA_SKILLS, mobs = crowd, expect = { "Poison Mist" } },
	-- GetBestAoECoord / GetBestAoETarget (optimized) must pick exactly what the old brute-force
	-- search picks, on 40 monsters, for ground and target-centered AoEs of several sizes
	crowd_dieter = { homuntype = 51, skills = DIETER_SKILLS, mobs = crowd, minAttacks = 1,
		checks = {
			["optimized AoE aiming matches the brute-force search"] = function()
				ActorPosCache = {} -- the world moved since the last AI() call
				local function bruteCoord(skill, level)
					local range = GetSkillInfo(skill, 2, level)
					local aoe = ((GetSkillAoESize(skill, level) or 1) - 1) / 2
					local mx, my = GetV(V_POSITION, MyID)
					local ox, oy = GetV(V_POSITION, OwnerID)
					local best, bx, by = 0, -1, -1
					for xx = mx - range, mx + range do
						for yy = my - range, my + range do
							local n = 0
							for k in pairs(Targets) do
								local x, y = GetV(V_POSITION, k)
								if GetTact(TACT_BASIC, k) ~= 0 and x < ox + 20 and x > ox - 20 and y < oy + 20 and y > oy - 20
									and math.abs(x - xx) <= aoe and math.abs(y - yy) <= aoe then
									n = n + AoEMobWeight(skill, k)
								end
							end
							if n > best + 1e-6 then best, bx, by = n, xx, yy end
						end
					end
					return bx, by
				end
				local function bruteTarget(skill, level)
					local best, res = 0, -1
					for k in pairs(Targets) do
						if GetTact(TACT_BASIC, k) ~= 0 and IsInAttackSight(MyID, k, skill, level) == true then
							local n = GetMobCount(skill, level, k, 1)
							if best < n then best, res = n, k end
						end
					end
					return res
				end
				local n = 0
				for _ in pairs(Targets) do n = n + 1 end
				if n < 10 then error("only " .. n .. " targets", 0) end
				for _, s in ipairs({ { MH_LAVA_SLIDE, 10 }, { MH_VOLCANIC_ASH, 5 }, { MH_XENO_SLASHER, 10 }, { MH_XENO_SLASHER, 1 } }) do
					local ax, ay = GetBestAoECoord(MyID, s[1], s[2])
					local bx, by = bruteCoord(s[1], s[2])
					if ax ~= bx or ay ~= by then
						error(("coord %d Lv%d: %s,%s vs %s,%s"):format(s[1], s[2], ax, ay, bx, by), 0)
					end
				end
				for _, s in ipairs({ { MH_HEILIGE_STANGE, 10 }, { MH_HEILIGE_STANGE, 1 }, { MH_XENO_SLASHER, 10 } }) do
					local a, b = GetBestAoETarget(MyID, s[1], s[2]), bruteTarget(s[1], s[2])
					if a ~= b then error(("target %d Lv%d: %s vs %s"):format(s[1], s[2], a, b), 0) end
				end
				return true
			end,
		} },

	-- rAthena data (fixtures/rathena.lua, regenerated by rathena_sync.py) --------------------
	rathena_skill_tree = { homuntype = 2, skills = {}, mobs = single, sp = 20, spregen = 1,
		checks = { ["SkillList/SkillInfo match the rAthena skill trees"] = checkSkillTrees } },
	damage_model = { homuntype = 2, skills = {}, mobs = single, private = true, sp = 20, spregen = 1, minAttacks = 0,
		checks = damageModelChecks() },
	-- the test server's passive benchmark: Eira and a zero-defense Neutral Poring for 60 seconds,
	-- no extra delay between skills. Run with HARNESS_DAMAGE=1 to see the expected damage.
	eira_dummy = { homuntype = 48, skills = EIRA_SKILLS,
		mobs = { {103,100,1002,{ def = 0, mdef = 0, flee = 0, element = "Neutral", elv = 1 }} },
		-- no cast reduction on the test server: casts of 1.5 s were measured at ~1.6 s each
		private = true, passive = true, sp = 6334, ticks = 600, castRatio = 1,
		-- the test client's H_Config.lua: area skills win even against one monster
		set = { AutoSkillDelay = 0, AutoMobMode = 2, AutoMobCount = 1, CastTimeRatio = .80,
			UseEiraXenoSlasher = 1, EiraXenoSlasherLevel = 10, UseEiraEraseCutter = 1,
			UseEiraTwisterCutter = 1, EiraTwisterCutterLevel = 10 },
		-- one target: Xeno Slasher only ties Eraser Cutter, so the cheaper Eraser Cutter is kept
		expect = { "Absolute Zephyr", "Twister Cutter", "Eraser Cutter" }, forbid = { "Xeno Slasher" } },
	-- Eleanor on rAthena: Sonic Claw needs a sphere, which only normal attacks in fighting style give
	eleanor_private = { homuntype = 52, skills = ELEANOR_SKILLS, mobs = single, private = true,
		set = { AutoComboMode = 0 },
		expect = { "Sonic Claw" } },
	eleanor_manual_style = { homuntype = 52, skills = ELEANOR_SKILLS, mobs = { {101,100} }, private = true,
		tactics = { [0] = { [7] = 8 } },
		set = { UseEleanorBlazingAndFurious = 0, UseEleanorTheOneFighterRises = 0, AutoComboSpheres = 3,
			EleanorDoNotSwitchMode = 1 },
		afterLoad = function()
			local realAI = AI
			local requested = false
			AI = function(id)
				if DoneInit ~= 0 and not requested and CastSkill == 0 then
					requested = true
					HarnessServer.spheres = 10
					MySpheres = 10
					OnSKILL_OBJECT_CMD(1, MH_STYLE_CHANGE, id)
				end
				return realAI(id)
			end
		end,
		expect = { "Style Change", "Tinder Breaker", "Continuous Brandishing Combo", "Eternal Quickening Combo" },
		checks = {
			["manual style change updates both server and AI"] = function()
				assert(HarnessServer.style == "grappling" and EleanorMode == GRAPPLING_MODE,
					"manual style change was not tracked")
				return true
			end,
			["TOFR and Blazing remain available in grappling style"] = function()
				local previous = {
					mode = EleanorMode,
					spheres = MySpheres,
					blazing = UseEleanorBlazingAndFurious,
					fighter = UseEleanorTheOneFighterRises,
					isSkillReady = IsSkillReady,
					isCastPaused = IsOffensiveCastPaused,
					shouldUseMobSkill = ShouldUseMobSkill,
				}
				EleanorMode = GRAPPLING_MODE
				MySpheres = 10
				UseEleanorBlazingAndFurious = 1
				UseEleanorTheOneFighterRises = 1
				IsSkillReady = function() return true end
				IsOffensiveCastPaused = function() return false end
				ShouldUseMobSkill = function() return true end
				local tofr = GetNewMobSkill(MyID, MyEnemy, CLASS_GRAPPLE_2)
				UseEleanorTheOneFighterRises = 0
				local blazing = GetNewMobSkill(MyID, MyEnemy, CLASS_GRAPPLE_2)
				EleanorMode = previous.mode
				MySpheres = previous.spheres
				UseEleanorBlazingAndFurious = previous.blazing
				UseEleanorTheOneFighterRises = previous.fighter
				IsSkillReady = previous.isSkillReady
				IsOffensiveCastPaused = previous.isCastPaused
				ShouldUseMobSkill = previous.shouldUseMobSkill
				return tofr == MH_THE_ONE_FIGHTER_RISES and blazing == MH_BLAZING_AND_FURIOUS
			end,
		} },
	eleanor_hidden_motion = { homuntype = 52, skills = ELEANOR_SKILLS, mobs = single, private = true,
		attackDelay = 100, attackMotion = 100,
		set = { UseEleanorBlazingAndFurious = 0, UseEleanorTheOneFighterRises = 0, AutoComboSpheres = 3, SphereTrackInterval = 200, SphereTrackFactor = 3 },
		expect = { "Sonic Claw", "Silvervein Rush", "Midnight Frenzy" },
		afterLoad = function()
			TimeoutWrites = 0
			local realUpdateTimeoutFile = UpdateTimeoutFile
			UpdateTimeoutFile = function(...)
				TimeoutWrites = TimeoutWrites + 1
				return realUpdateTimeoutFile(...)
			end
			local realDoSkill = DoSkill
			DoSkill = function(skill, ...)
				if skill == MH_SILVERVEIN_RUSH or skill == MH_MIDNIGHT_FRENZY then
					assert(CastSkill == 0, "combo advanced before the previous cast was confirmed")
				end
				return realDoSkill(skill, ...)
			end
			local realGetV = GetV
			GetV = function(kind, id, ...)
				if kind == V_MOTION and id == MyID then
					local value = realGetV(kind, id, ...)
					if value == MOTION_ATTACK or value == MOTION_ATTACK2 then return MOTION_STAND end
					return value
				end
				return realGetV(kind, id, ...)
			end
		end,
		checks = {
			["fast Eleanor completes at least six combos in 30 seconds"] = function()
				local completed = 0
				for _, cast in ipairs(HarnessCasts) do
					if cast.skill == MH_MIDNIGHT_FRENZY and cast.ok then completed = completed + 1 end
				end
				assert(completed >= 6, "too few completed combos: " .. completed)
				return true
			end,
			["sphere estimate saves the timeout file at most once per interval"] = function()
				NextTimeoutFileWrite = 0
				local before = TimeoutWrites
				UpdateTimeoutFileThrottled()
				UpdateTimeoutFileThrottled()
				assert(TimeoutWrites == before + 1, "expected one write, got " .. (TimeoutWrites - before))
				NextTimeoutFileWrite = GetTick()
				UpdateTimeoutFileThrottled()
				assert(TimeoutWrites == before + 2, "write after the interval was skipped")
				return true
			end,
		} },
	-- The AI asks for an attack every tick but the estimate must throttle those commands.
	eleanor_spheres = { homuntype = 52, skills = ELEANOR_SKILLS, mobs = single, private = true,
		set = { AutoComboMode = 0 },
		expect = { "Sonic Claw" },
		afterLoad = function()
			local realAI = AI
			SphereOverMax = -10
			AI = function(id)
				local r = realAI(id)
				local over = MySpheres - HarnessServer.spheres
				if over > SphereOverMax then SphereOverMax = over end
				return r
			end
		end,
		checks = {
			["the estimate never runs more than 1 sphere ahead of the server"] = function()
				if SphereOverMax > 1 then error(("ran %.2f spheres ahead"):format(SphereOverMax), 0) end
				return true
			end,
		} },
	-- real monsters: plants (Ai 06) next to an aggressive Zombie
	plants_bayeri = { homuntype = 49, skills = BAYERI_SKILLS, mobs = { {103,100,1078}, {103,101,1080}, {104,100,1015} },
		checks = plantChecks() },
	plants_bayeri_private = { homuntype = 49, skills = BAYERI_SKILLS, private = true,
		mobs = { {103,100,1078}, {103,101,1080}, {104,100,1015} }, checks = plantChecks() },
	-- passive Porings (Ai 02) don't attack anyone until the homunculus hits them
	porings_private = { homuntype = 2, skills = {}, mobs = { {103,100,1002}, {104,101,1002} }, private = true,
		sp = 20, spregen = 1, minAttacks = 50,
		checks = {
			["hit Porings fight back"] = function()
				for _, m in ipairs(HarnessMonsters()) do
					if (m.hitsTaken or 0) > 0 and m.target ~= 2001 and m.ra then return false end
				end
				return true
			end,
		} },

	-- Monster database (USER_AI/MobInfo.lua) ------------------------------------------------
	mobinfo_data = { homuntype = 2, skills = {}, mobs = single, sp = 20, spregen = 1,
		checks = {
			["MobInfo.lua is loaded (run tools/harness/rathena_sync.py)"] = function() return MobInfo ~= nil end,
			["Poring: Water 1, no flags"] = function()
				local p = MobInfo[1002]
				return p[2] == 1 and p[3] == 1 and p[5] == 0
			end,
			["Baphomet is a boss MVP, Red Plant a plant"] = function()
				return HasMobFlag(MobInfo[1039], MOB_FLAG_MVP) and HasMobFlag(MobInfo[1039], MOB_FLAG_BOSS)
					and HasMobFlag(MobInfo[1078], MOB_FLAG_PLANT) and not HasMobFlag(MobInfo[1002], MOB_FLAG_PLANT)
			end,
			["skill elements: Lava Slide fire, Heilige Stange holy"] = function()
				return SkillElement[MH_LAVA_SLIDE] == 3 and SkillElement[MH_HEILIGE_STANGE] == 6
			end,
			["element table: fire on water 1 = 90%, fire on fire 2 = 0%"] = function()
				return ElementFix[1][3][1] == 90 and ElementFix[2][3][3] == 0
			end,
		} },
	-- the default limit (50%) still lets fire hit a Water 1 Poring (90%)...
	dieter_element_ok = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster, minAttacks = 20,
		expect = { "Lava Slide" } },
	-- ...a stricter limit makes Dieter leave its fire attacks out against it
	dieter_element_skip = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster, minAttacks = 20,
		set = { SkillElementMinRate = 95 },
		forbid = { "Lava Slide" },
		checks = {
			["Lava Slide does 90% to a Poring"] = function()
				local m = HarnessMonsters()[1]
				return SkillElementRate(MH_LAVA_SLIDE, m.id) == 90 and not SkillElementOK(MH_LAVA_SLIDE, m.id)
			end,
		} },
	-- UseMobInfo = 0 brings back the old behavior
	dieter_element_off = { homuntype = 51, skills = DIETER_SKILLS, mobs = cluster, minAttacks = 20,
		set = { SkillElementMinRate = 95, UseMobInfo = 0 }, expect = { "Lava Slide" } },
	-- an MVP standing next to a Poring: with BossAggro = 1 (default) the homunculus leaves it alone
	boss_mvp_ignored = { homuntype = 2, skills = {}, mobs = { {103,100,1039}, {98,100,1002} }, passive = true,
		sp = 20, spregen = 1, minAttacks = 20,
		checks = {
			["the MVP is never attacked, the Poring is"] = function()
				local boss, poring = 0, 0
				for _, m in ipairs(HarnessMonsters()) do
					if m.class == 1039 then boss = m.hitsTaken or 0 else poring = poring + (m.hitsTaken or 0) end
				end
				return boss == 0 and poring > 0
			end,
		} },
	-- ...but defends the owner when the MVP attacks
	boss_mvp_defend = { homuntype = 2, skills = {}, mobs = { {103,100,1039} }, sp = 20, spregen = 1, minAttacks = 20 },
	-- BossAggro = 0: tactics decide, the default tactic attacks it
	boss_mvp_tactics = { homuntype = 2, skills = {}, mobs = { {103,100,1039} }, passive = true,
		sp = 20, spregen = 1, minAttacks = 20, set = { BossAggro = 0 } },
	-- plants without a tactics row (they normally have one): no skills on them (PlantSkills = 0)
	plants_no_tactics = { homuntype = 49, skills = BAYERI_SKILLS, dropTactics = { 1078, 1080 },
		mobs = { {103,100,1078}, {103,101,1080}, {104,100,1015} }, checks = plantChecks() },
	-- Mixed elements: a Fire 2 monster (immune to fire) in front of three Earth 2 ones (175% from fire).
	-- Dieter must still use Lava Slide as an attack (the pack makes it worth it) and lay it so
	-- the Earth pack is inside.
	mixed_element_dieter = { homuntype = 51, skills = DIETER_SKILLS, minAttacks = 1, ticks = 400,
		set = { LavaSlideMode = 0 },
		mobs = { {102,100,1673}, {104,102,1672}, {105,102,1678}, {104,103,1672} },
		checks = {
			["Lava Slide was cast covering the Earth pack"] = function()
				local n = 0
				for _, c in ipairs(HarnessCasts) do
					if c.ok and c.skill == MH_LAVA_SLIDE then
						n = n + 1
						for _, m in ipairs(HarnessMonsters()) do
							if m.class ~= 1673 and math.max(math.abs(c.a - m.x), math.abs(c.b - m.y)) > 3 then
								return false
							end
						end
					end
				end
				return n > 0
			end,
			["the weighted count ignores the immune Dimik"] = function()
				local fire, earth
				for _, m in ipairs(HarnessMonsters()) do
					if m.class == 1673 then fire = m.id elseif not earth then earth = m.id end
				end
				return AoEMobWeight(MH_LAVA_SLIDE, fire) == 0 and AoEMobWeight(MH_LAVA_SLIDE, earth) == 1.75
			end,
		} },
	-- only Fire monsters: no fire skill at all
	fire_immune_dieter = { homuntype = 51, skills = DIETER_SKILLS, minAttacks = 20,
		mobs = { {102,100,1673}, {103,101,1673}, {103,99,1673} }, forbid = { "Lava Slide", "Blast Forge" },
		set = { UseDieterBlastForge = 1, LavaSlideMode = 0 } },
	-- KiteByRange: the monster (range 9, not attacking anybody) uses KiteParanoidThreshold 2, so the
	-- kite starts at 2 + 9 - 1 = 10 cells with a step that takes us out of its range; off, it only
	-- starts within KiteParanoidThreshold
	kite_by_range = kiteScenario(1, {
		["kites right away, with a step that leaves its range"] = function()
			local k = KITE_FIRST
			if k == nil then error("the AI never kited", 0) end
			if not (k[1] > 2 and k[2] ~= nil and k[1] + k[2] > 9) then
				error(("first kite at distance %s with step %s"):format(tostring(k[1]), tostring(k[2])), 0)
			end
			return true
		end }),
	-- KiteParanoid: kite a monster that is not on us yet, with KiteParanoidThreshold instead of
	-- KiteThreshold. The monster is KITE_REACT (by tactic) and passive, so only the option can
	-- start the kite.
	kite_paranoid = { homuntype = 2, skills = {}, mobs = { {103,100} }, passive = true, minAttacks = 0,
		set = { KiteMonsters = 1, ForceKite = 1, KiteParanoid = 1, KiteByRange = 0, UseIdleWalk = 0 },
		tactics = { [1002] = { [1] = 0, [3] = 1 } }, -- TACT_BASIC = TACT_IGNORE, TACT_KITE = KITE_REACT
		afterLoad = function()
			local real = DoKiteAdjust
			DoKiteAdjust = function(myid, enemy, minstep)
				if KITE_FIRST == nil then KITE_FIRST = { GetDistanceA(myid, enemy), minstep } end
				return real(myid, enemy, minstep)
			end
		end,
		checks = {
			["kites a monster that is not attacking anyone yet"] = function()
				local k = KITE_FIRST
				return k ~= nil and k[1] <= 2
			end,
		} },

	kite_paranoid_off = { homuntype = 2, skills = {}, mobs = { {103,100} }, passive = true, minAttacks = 0,
		set = { KiteMonsters = 1, ForceKite = 1, KiteByRange = 0, UseIdleWalk = 0 },
		tactics = { [1002] = { [1] = 0, [3] = 1 } }, -- TACT_BASIC = TACT_IGNORE, TACT_KITE = KITE_REACT
		afterLoad = function()
			local real = DoKiteAdjust
			DoKiteAdjust = function(myid, enemy, minstep)
				if KITE_FIRST == nil then KITE_FIRST = { GetDistanceA(myid, enemy), minstep } end
				return real(myid, enemy, minstep)
			end
		end,
		checks = {
			["without the option it does not kite a monster that ignores us"] = function()
				return KITE_FIRST == nil
			end,
		} },

	kite_range_off = kiteScenario(0, {
		["does not kite until the monster is within KiteParanoidThreshold"] = function()
			local k = KITE_FIRST
			return k == nil or (k[1] <= 2 and k[2] == nil)
		end }),
	-- TargetPriority: SelectEnemy on a fixed set of equal-tactics monsters (plant, Fire 2 immune to
	-- Lava Slide, an isolated Earth 2 monster and a pack of three), with TargetPriority 0 and 1
	target_priority = { homuntype = 51, skills = DIETER_SKILLS, minAttacks = 0, dropTactics = { 1078 },
		set = { LavaSlideMode = 0 },
		mobs = { {101,101,1078}, {103,100,1673}, {104,102,1672}, {105,102,1672}, {104,103,1672}, {99,100,1672} },
		checks = (function()
			local spots = { {101,101}, {103,100}, {104,102}, {105,102}, {104,103}, {99,100} }
			-- picks[name] = id the AI chooses among the given monsters (indexes into spots) with TargetPriority tp
			local function pick(tp, indexes, aggroIndex)
				TargetPriority = tp
				AutoSkillCooldown[MH_LAVA_SLIDE] = 0
				TactRowCache, MobInfoCache, ActorClassCache, ActorPosCache = {}, {}, {}, {}
				local ids = {}
				for _, m in ipairs(HarnessMonsters()) do ids[#ids + 1] = m.id end
				table.sort(ids)
				Targets = {}
				for i, id in ipairs(ids) do
					local m = HarnessMob(id)
					m.dead, m.x, m.y = nil, spots[i][1], spots[i][2]
					Targets[id] = { 3, 0 }
				end
				local home = HarnessMob(MyID)
				home.x, home.y = 101, 100
				local enemys = {}
				for _, i in ipairs(indexes) do
					local attacking = i == aggroIndex
					enemys[ids[i]] = { 3, attacking and 1 or 0, TACT_ATTACK_L, 0 }
				end
				Unreachable = {}
				return SelectEnemy(enemys), ids, enemys
			end
			local function expectPick(tp, indexes, wantIndex, aggroIndex)
				local got, ids, enemys = pick(tp, indexes, aggroIndex)
				if got ~= ids[wantIndex] then
					local ctx = TargetPriorityContext()
					local keys = {}
					for k in pairs(enemys) do keys[#keys + 1] = k end
					table.sort(keys)
					local w = ctx.aoe and AoEClusterWeights(ctx.aoe, keys) or {}
					local parts = {}
					for _, k in ipairs(keys) do
						parts[#parts + 1] = ("%d:cluster=%s,immune=%s"):format(k, tostring(w[k]), tostring(TargetImmuneToSkills(ctx, k)))
					end
					error(("TargetPriority=%d picked monster %s, wanted #%d (%s); aoe=%s skills=%d %s"):format(
						tp, tostring(got), wantIndex, tostring(ids[wantIndex]), ctx.aoe and ctx.aoe[1] or "none",
						#ctx.skills, table.concat(parts, " ")), 0)
				end
				return true
			end
			return {
				["off: the closest wins, plant included"] = function() return expectPick(0, { 1, 2, 3 }, 1) end,
				["on: the plant goes last"] = function() return expectPick(1, { 1, 2, 3 }, 3) end,
				["on: a monster immune to the skills goes after one that is not"] = function() return expectPick(1, { 2, 3 }, 3) end,
				["off: the immune monster is closer so it wins"] = function() return expectPick(0, { 2, 3 }, 2) end,
				["on: the one attacking us goes before a closer one"] = function() return expectPick(1, { 3, 4 }, 4, 4) end,
				["off: the closer one wins over the attacker"] = function() return expectPick(0, { 3, 4 }, 3, 4) end,
				["on: the pack is preferred to an isolated monster that is closer"] = function() return expectPick(1, { 6, 3 }, 3) end,
				["off: the isolated monster is closer so it wins"] = function() return expectPick(0, { 6, 3 }, 6) end,
			}
		end)() },

	-- ------------------------------------------------------------------
	-- Unit-style regressions for paths the timed scenarios above never take.
	-- ------------------------------------------------------------------

	-- TargetPriority=1 ranks targets by the AoE cluster they would be in. The cluster table is
	-- built from Targets, but SelectEnemy also gets an opportunistic "current enemy" that may have
	-- left the list (the monster being left for a better one). It must still get its weight
	-- computed on demand instead of being ranked as cluster 0.
	target_priority_outside_targets = { homuntype = 51, skills = DIETER_SKILLS, minAttacks = 0,
		set = { LavaSlideMode = 0 },
		mobs = { {104,102,1672}, {105,102,1672}, {104,103,1672}, {99,100,1672} },
		checks = {
			["a current enemy outside Targets gets its cluster weight on demand"] = function()
				TargetPriority = 1
				AutoSkillCooldown[MH_LAVA_SLIDE] = 0
				TactRowCache, MobInfoCache, ActorClassCache, ActorPosCache = {}, {}, {}, {}
				TargetPriorityCtx, TargetClusterWeightsCache = nil, nil
				local home = HarnessMob(MyID)
				home.x, home.y = 101, 100
				Targets = {}
				local ids = {}
				for _, m in ipairs(HarnessMonsters()) do
					Targets[m.id] = { 3, 0 }
					ids[#ids + 1] = m.id
				end
				table.sort(ids)
				-- the pack and the isolated monster are Targets; the opportunistic one is not
				local rogue = ids[1]
				for _, id in ipairs(ids) do
					if HarnessMob(id).x == 104 and HarnessMob(id).y == 102 then rogue = id end
				end
				Targets[rogue] = nil
				local ctx = GetTargetPriorityContext()
				if ctx.aoe == nil then error("the scenario has no area skill context", 0) end
				local cluster = GetTargetClusterWeights()
				if cluster[rogue] ~= nil then error("the rogue target is in the cluster table already", 0) end
				local enemys = {}
				for _, id in ipairs(ids) do
					if id ~= rogue then enemys[id] = { 3, 0, TACT_ATTACK_L, 0 } end
				end
				SelectEnemy(enemys, rogue)
				local now = GetTargetClusterWeights()[rogue]
				local want = AoEClusterWeights(ctx.aoe, { rogue })[rogue]
				if now == nil then error("still no cluster weight for the rogue target", 0) end
				if now ~= want then
					error(("cluster weight %d, expected %d"):format(now, want), 0)
				end
				if now < 2 then error(("cluster weight %d, expected the pack"):format(now), 0) end
				return true
			end,
		} },

	-- Losing the target has to clear the per-target skill counter: it gates tactics with a
	-- finite cast count (MyTact rows with -1/-3/-4, e.g. Orc Zombie, Zenorc).
	skill_counter_reset = { homuntype = 2, skills = {}, mobs = single, passive = true,
		minAttacks = 0, ticks = 3,
		afterLoad = function()
			local realAI = AI
			local done = false
			AI = function(id)
				realAI(id)
				if done then return end
				done = true
				local realIdle, realFollow = OnIDLE_ST, OnFOLLOW_ST
				OnIDLE_ST, OnFOLLOW_ST = function() end, function() end
				MyState, MyEnemy, MySkillUsedCount = ATTACK_ST, 0, 7
				OnATTACK_ST() -- takes the "target gone" branch
				OnIDLE_ST, OnFOLLOW_ST = realIdle, realFollow
				PROBE_SKILL_COUNT = MySkillUsedCount
			end
		end,
		checks = {
			["losing the target resets MySkillUsedCount"] = function()
				return PROBE_SKILL_COUNT == 0
			end,
		} },

	-- GetBestBrandishTarget must return the actor id; Targets[id] is the {motion, class} row.
	brandish_target_id = { homuntype = 2, skills = {}, mobs = { {102,100} }, passive = true,
		minAttacks = 0, ticks = 3,
		afterLoad = function()
			local realAI = AI
			local done = false
			AI = function(id)
				realAI(id)
				if done then return end
				done = true
				PROBE_BRANDISH = GetBestBrandishTarget(MyID)
			end
		end,
		checks = {
			["GetBestBrandishTarget returns an actor id"] = function()
				return type(PROBE_BRANDISH) == "number" and Targets[PROBE_BRANDISH] ~= nil
			end,
		} },

	-- convpriority(): a react-low monster that is attacking us must rank like attack-low,
	-- not below every other monster (SelectEnemy compares these numbers).
	convpriority_values = { homuntype = 2, skills = {}, mobs = single, passive = true,
		minAttacks = 0, ticks = 2,
		checks = {
			["react-low while attacked ranks like attack-low"] = function()
				return convpriority(TACT_REACT_L, 1) == 2
			end,
			["react-low while ignored stays at the bottom"] = function()
				return convpriority(TACT_REACT_L, 0) == 0
			end,
			["attack-low and attack-mid keep their order"] = function()
				return convpriority(TACT_ATTACK_L, 1) == 1 and convpriority(TACT_ATTACK_M, 1) == 4
			end,
			["react-mid and react-high keep their values"] = function()
				return convpriority(TACT_REACT_M, 1) == TACT_REACT_M
					and convpriority(TACT_REACT_H, 1) == TACT_REACT_H
			end,
			["ignore stays at the bottom"] = function()
				return convpriority(TACT_IGNORE, 1) == 0
			end,
		} },

	-- Owner sits down: the AI must rest at RestXOff/RestYOff from the owner and leave REST_ST
	-- when the owner stands up.
	rest_owner_sits = { homuntype = 2, skills = {}, mobs = {}, passive = true,
		minAttacks = 0, ticks = 70,
		onTick = function(world, now, owner)
			restTick = (restTick or 0) + 1
			if restTick == 10 then world[owner].motion = MOTION_SIT end
			if restTick == 40 then world[owner].motion = MOTION_STAND end
		end,
		afterLoad = function()
			restTick = 0
			local realAI = AI
			AI = function(id)
				realAI(id)
				if restTick >= 12 and restTick <= 38 and MyState == REST_ST then SAW_REST = true end
				if restTick >= 45 and MyState ~= REST_ST then LEFT_REST = true end
			end
		end,
		checks = {
			["owner sitting puts the homunculus in REST_ST"] = function() return SAW_REST == true end,
			["owner standing leaves REST_ST"] = function() return LEFT_REST == true end,
		} },

	-- Patrol command: sets the state and destination, and the homunculus walks towards it.
	patrol_command = { homuntype = 2, skills = {}, mobs = {}, passive = true,
		minAttacks = 0, ticks = 30,
		afterLoad = function()
			local realAI = AI
			local issued = false
			AI = function(id)
				realAI(id)
				if not issued then
					issued = true
					OnPATROL_CMD(110, 100)
					PATROL_STATE, PATROL_DEST, PATROL_FROM = MyState, MyDestX, MyPatrolX
				elseif GetV(V_POSITION, MyID) ~= 101 then
					MOVED_TO_PATROL = true
				end
			end
		end,
		checks = {
			["patrol command sets PATROL_CMD_ST and the destination"] = function()
				return PATROL_STATE == PATROL_CMD_ST and PATROL_DEST == 110 and PATROL_FROM == 101
			end,
			["the homunculus moves towards the patrol point"] = function() return MOVED_TO_PATROL == true end,
		} },

	-- Tank tactic: a passive monster marked TACT_TANK must be picked by the tank list (normal
	-- targeting excludes -1). The owner is not attacked, so only the tank path can engage it.
	tank_tactic = { homuntype = 2, skills = {}, mobs = { {110,100} }, passive = true,
		minAttacks = 0, ticks = 40,
		-- -1 = TACT_TANK (this file is parsed before Const_.lua defines the constants)
		tactics = { [1002] = { [1] = -1 } },
		checks = {
			["a passive monster with a tank tactic is engaged"] = function()
				return MyEnemy == 60001 and (MyState == TANKCHASE_ST or MyState == TANK_ST)
			end,
		} },

	-- A monster attacked by the owner's retainer (another homunculus/mercenary) must be reachable
	-- as a friend target. The monster is REACT_L and passive, so the normal enemy list never
	-- includes it: only the FriendTargets built from the actor loop can pick it.
	friend_target_retainer = { homuntype = 2, skills = {}, mobs = { {120,100} }, passive = true,
		minAttacks = 0, ticks = 80,
		-- 5 = TACT_REACT_L (this file is parsed before Const_.lua defines the constants)
		tactics = { [1002] = { [1] = 5 } },
		retainer = { id = 3001, x = 118, y = 100, target = 1 },
		afterLoad = function()
			MyFriends[3001] = RETAINER
		end,
		checks = {
			["a monster attacked by a retainer becomes the homunculus target"] = function()
				return MyEnemy == 60001
			end,
		} },

	-- Legacy HOLD command (OnHOLD_CMD -> HOLD_CMD_ST): the homunculus stands its ground and hits
	-- an attacker that is already inside its attack range.
	hold_command = { homuntype = 2, skills = {}, mobs = { {102,100} },
		minAttacks = 1, ticks = 60,
		afterLoad = function()
			OnHOLD_CMD()
			HOLD_STATE, HOLD_DESTX, HOLD_DESTY = MyState, MyDestX, MyDestY
			local realAI = AI
			AI = function(id)
				realAI(id)
				local x, y = GetV(V_POSITION, MyID)
				if MyState ~= HOLD_CMD_ST then HOLD_LEFT = true end
				if x ~= 101 or y ~= 100 then HOLD_MOVED = true end
			end
		end,
		checks = {
			["the hold command sets HOLD_CMD_ST and clears the destination"] = function()
				return HOLD_STATE == HOLD_CMD_ST and HOLD_DESTX == 0 and HOLD_DESTY == 0
			end,
			["the homunculus never leaves HOLD_CMD_ST"] = function() return HOLD_LEFT ~= true end,
			["an attacker in reach is attacked"] = function() return (HarnessMob(60001).hitsTaken or 0) > 0 end,
		} },

	-- HOLD has no chase: an attacker out of reach is dropped instead of followed. The AI is put in
	-- HOLD_CMD_ST before the first tick, so the idle targeting never runs.
	hold_command_range = { homuntype = 2, skills = {}, mobs = { {103,100} },
		minAttacks = 0, ticks = 60,
		afterLoad = function()
			OnHOLD_CMD()
			local realAI = AI
			AI = function(id)
				realAI(id)
				if MyState ~= HOLD_CMD_ST then HOLD_LEFT = true end
			end
		end,
		checks = {
			["an attacker out of reach is neither chased nor attacked"] = function()
				local h = HarnessMob(2001)
				return HOLD_LEFT ~= true and (h.attacks or 0) == 0 and h.x == 101 and h.y == 100
			end,
		} },

	-- Legacy ground-skill command (OnSKILL_AREA_CMD -> SKILL_AREA_CMD_ST): out of range of the
	-- commanded cell the homunculus walks into range first, then casts there and returns to IDLE.
	skill_area_command = { homuntype = 51, skills = DIETER_SKILLS, mobs = {}, passive = true,
		minAttacks = 0, ticks = 40, expect = { "Lava Slide" },
		afterLoad = function()
			OnSKILL_AREA_CMD(5, MH_LAVA_SLIDE, 112, 100)
			SKILLAREA_STATE, SKILLAREA_DESTX, SKILLAREA_DESTY = MyState, MyDestX, MyDestY
			local realAI = AI
			AI = function(id)
				realAI(id)
				local x = GetV(V_POSITION, MyID)
				if x > (SKILLAREA_MAX_X or 0) then SKILLAREA_MAX_X = x end
				-- the command state is left as soon as the skill is cast (IDLE_ST and its idle
				-- walk/buff follow-ups are the normal behavior again)
				if MyState ~= SKILL_AREA_CMD_ST then SKILLAREA_LEFT = true end
			end
		end,
		checks = {
			["the area command sets SKILL_AREA_CMD_ST and the ground cell"] = function()
				return SKILLAREA_STATE == SKILL_AREA_CMD_ST and SKILLAREA_DESTX == 112 and SKILLAREA_DESTY == 100
			end,
			["the homunculus walks towards the cell before casting"] = function()
				return (SKILLAREA_MAX_X or 0) >= 104
			end,
			["the skill is cast on the commanded cell"] = function()
				for _, c in ipairs(HarnessCasts) do
					if c.ok and c.kind == "gnd" and c.name == "Lava Slide" and c.a == 112 and c.b == 100 then
						return true
					end
				end
				return false
			end,
			["the command state ends with no pending skill"] = function()
				return SKILLAREA_LEFT == true and MyState ~= SKILL_AREA_CMD_ST and MySkill == 0
			end,
		} },

	-- Map change: the client reloads every AI file and the party reappears somewhere else. The
	-- reloaded AI must start from a fresh state, apply the per-type preset again and fight the
	-- monsters of the new map without a single cast the server refuses.
	reload_map_change = { homuntype = 51, skills = DIETER_SKILLS, mobs = { {103,100} },
		minAttacks = 2, ticks = 400, reloadAt = 150,
		afterReload = function()
			RELOAD_TICK, RELOAD_ATTACKS = GetTick(), HarnessMob(2001).attacks or 0
			-- doInit() only runs inside the next AI() call, so this is the raw state of the freshly
			-- loaded files
			RELOAD_STATE = MyState
			-- the client warps the party; the monster stands where the new map spawns it
			local owner, homun, mob = HarnessMob(2000001), HarnessMob(2001), HarnessMob(60001)
			owner.x, owner.y = 140, 140
			homun.x, homun.y = 141, 140
			mob.x, mob.y = 143, 140
		end,
		onTick = function(world, now)
			if RELOAD_TICK and now > RELOAD_TICK then
				if MyState == CHASE_ST or MyState == ATTACK_ST then ENGAGED_AFTER_RELOAD = true end
				if TypeConfigApplied == "Dieter" then TYPE_AFTER_RELOAD = true end
			end
		end,
		checks = {
			["the AI is reloaded after it has been fighting"] = function() return (RELOAD_ATTACKS or 0) > 0 end,
			["the reloaded AI starts from a fresh IDLE_ST"] = function() return RELOAD_STATE == IDLE_ST end,
			["the per-type preset is applied again after the reload"] = function()
				return TYPE_AFTER_RELOAD == true and AutoMobCount == 1
			end,
			["the homunculus engages the monsters of the new map"] = function()
				return ENGAGED_AFTER_RELOAD == true and MyEnemy == 60001
			end,
			["it keeps attacking after the map change"] = function()
				return (HarnessMob(2001).attacks or 0) > (RELOAD_ATTACKS or 0) + 2
			end,
			["no cast is refused after the map change"] = function()
				return HarnessRefusedSince(RELOAD_TICK) == 0
			end,
		} },

	-- Legacy MOVE command (OnMOVE_CMD -> MOVE_CMD_ST): walks to the ordered cell, goes back to
	-- IDLE_ST on arrival, and a bogus destination (off the owner's screen) is disregarded without
	-- touching the state or the current order.
	move_command = { homuntype = 2, skills = {}, mobs = {}, passive = true,
		minAttacks = 0, ticks = 60, set = { UseIdleWalk = 0 },
		afterLoad = function()
			local realAI = AI
			local phase = 1
			AI = function(id)
				realAI(id)
				local x, y = GetV(V_POSITION, MyID)
				if phase == 1 then
					OnMOVE_CMD(106, 100)
					MOVE_STATE = MyState
					phase = 2
				elseif phase == 2 and x >= 106 and MyState ~= MOVE_CMD_ST then
					MOVE_ARRIVED_STATE = MyState
					MOVE_ARRIVED_X = x
					local stateBefore, orderBefore = MyState, MyMoveX
					-- 30 cells from the owner: the client would never accept this
					OnMOVE_CMD(130, 100)
					MOVE_BAD_SAME = MyState == stateBefore and MyMoveX == orderBefore
					phase = 3
				end
			end
		end,
		checks = {
			["the move command sets MOVE_CMD_ST"] = function() return MOVE_STATE == MOVE_CMD_ST end,
			["the homunculus walks to the ordered cell and leaves MOVE_CMD_ST"] = function()
				return MOVE_ARRIVED_X == 106 and MOVE_ARRIVED_STATE ~= MOVE_CMD_ST
			end,
			["a destination outside the owner's screen is disregarded"] = function()
				return MOVE_BAD_SAME == true and HarnessMob(2001).x < 110
			end,
		} },

	-- Legacy STOP command (OnSTOP_CMD): drops the chase and the pending skill and goes back to
	-- IDLE_ST, so the next tick targets again from scratch.
	stop_command = { homuntype = 2, skills = {}, mobs = { {106,100} },
		minAttacks = 0, ticks = 40,
		afterLoad = function()
			local realAI = AI
			local n = 0
			AI = function(id)
				realAI(id)
				n = n + 1
				if n == 25 then
					STOP_BEFORE_STATE, STOP_BEFORE_ENEMY = MyState, MyEnemy
					OnSTOP_CMD()
					STOP_STATE, STOP_ENEMY = MyState, MyEnemy
					STOP_DESTX, STOP_DESTY, STOP_SKILL = MyDestX, MyDestY, MySkill
				end
			end
		end,
		checks = {
			["the homunculus was chasing before the stop"] = function()
				return (STOP_BEFORE_STATE == CHASE_ST or STOP_BEFORE_STATE == ATTACK_ST)
					and STOP_BEFORE_ENEMY == 60001
			end,
			["the stop command returns to IDLE_ST and clears the order"] = function()
				return STOP_STATE == IDLE_ST and STOP_ENEMY == 0 and STOP_DESTX == 0 and STOP_DESTY == 0
					and STOP_SKILL == 0
			end,
		} },

	-- Legacy ATTACK_AREA command (OnATTACK_AREA_CMD -> ATTACK_AREA_CMD_ST): an enemy of the owner
	-- inside the area becomes the target, so the area order turns into a chase.
	attack_area_command = { homuntype = 2, skills = {}, mobs = { {103,100} },
		minAttacks = 1, ticks = 60,
		afterLoad = function()
			local realAI = AI
			local issued = false
			AI = function(id)
				realAI(id)
				if not issued then
					issued = true
					OnATTACK_AREA_CMD(108, 105)
					AREA_STATE, AREA_DESTX = MyState, MyDestX
					AREA_ENEMY = MyEnemy
				end
			end
		end,
		checks = {
			["the area command sets ATTACK_AREA_CMD_ST with no target yet"] = function()
				return AREA_STATE == ATTACK_AREA_CMD_ST and AREA_DESTX == 108 and AREA_ENEMY == 0
			end,
			["an enemy of the owner inside the area is chased"] = function()
				return MyEnemy == 60001 and (MyState == CHASE_ST or MyState == ATTACK_ST)
			end,
		} },

	-- Same command with nothing to fight: the homunculus walks to the area and then goes back to
	-- IDLE_ST (the arrival branch).
	attack_area_arrival = { homuntype = 2, skills = {}, mobs = {}, passive = true,
		minAttacks = 0, ticks = 60, set = { UseIdleWalk = 0 },
		afterLoad = function()
			local realAI = AI
			local issued = false
			AI = function(id)
				realAI(id)
				local x, y = GetV(V_POSITION, MyID)
				if not issued then
					issued = true
					OnATTACK_AREA_CMD(104, 100)
					AREA_SEEN = MyState == ATTACK_AREA_CMD_ST
				elseif x == 104 and y == 100 and MyState == IDLE_ST then
					AREA_ARRIVED_STATE = MyState
					AREA_ARRIVED_X = x
				end
			end
		end,
		checks = {
			["the area command is entered and then left at the destination"] = function()
				return AREA_SEEN == true and AREA_ARRIVED_X == 104 and AREA_ARRIVED_STATE == IDLE_ST
			end,
		} },

	-- Legacy FOLLOW command (OnFOLLOW_CMD): the first call follows the owner at FollowStayBack,
	-- a second call while following goes back to IDLE_ST and the homunculus stops following.
	follow_command = { homuntype = 2, skills = {}, mobs = {}, passive = true,
		minAttacks = 0, ticks = 120,
		set = { FollowStayBack = 2, UseIdleWalk = 0 },
		afterLoad = function()
			local realAI = AI
			local n = 0
			AI = function(id)
				realAI(id)
				n = n + 1
				if n == 1 then
					OnFOLLOW_CMD()
					FOLLOW_STATE = MyState
				elseif n == 40 then
					FOLLOW_TOGGLE_STATE = MyState
					OnFOLLOW_CMD()
					FOLLOW_OFF_STATE = MyState
				end
				if MyState == FOLLOW_CMD_ST and FOLLOW_OFF_STATE ~= nil then FOLLOW_REENTERED = true end
			end
		end,
		onTick = function(world, now, owner, homun)
			-- the owner walks away while the homunculus follows, then keeps walking after the toggle
			if now > 2000 and now <= 3400 then world[owner].x = world[owner].x + 1 end
			if now > 5000 and now <= 7300 then world[owner].x = world[owner].x + 1 end
			local gap = math.abs(world[owner].x - world[homun].x)
			if FOLLOW_OFF_STATE == nil then
				if gap > (FOLLOW_MAX_GAP or 0) then FOLLOW_MAX_GAP = gap; FOLLOW_MAX_GAP_AT = now end
			elseif gap > (IDLE_MAX_GAP or 0) then
				IDLE_MAX_GAP = gap
			end
		end,
		checks = {
			["the follow command sets FOLLOW_CMD_ST"] = function() return FOLLOW_STATE == FOLLOW_CMD_ST end,
			["the homunculus follows the walking owner"] = function()
				return FOLLOW_TOGGLE_STATE == FOLLOW_CMD_ST and HarnessMob(2001).x >= 108
			end,
			["while following it stays within FollowStayBack"] = function()
				return (FOLLOW_MAX_GAP or 99) <= 3
			end,
			["a second follow command goes back to IDLE_ST"] = function()
				return FOLLOW_OFF_STATE == IDLE_ST and FOLLOW_REENTERED ~= true
			end,
			["only the idle distance rule applies again after the toggle"] = function()
				return (IDLE_MAX_GAP or 0) >= 4
			end,
		} },

	-- SKILL_OBJECT_CMD on a player: not a monster, so the command uses SKILL_OBJECT_CMD_ST, walks
	-- into the skill range and casts on that actor.
	skill_object_command = { homuntype = 49, skills = BAYERI_SKILLS, mobs = {}, passive = true,
		minAttacks = 0, ticks = 40, expect = { "Glanzen Spies" },
		player = { id = 3002, x = 106, y = 100 },
		afterLoad = function()
			OnSKILL_OBJECT_CMD(10, MH_GLANZEN_SPIES, 3002)
			SO_STATE, SO_TARGET, SO_SKILL = MyState, MyEnemy, MySkill
			local realAI = AI
			AI = function(id)
				realAI(id)
				if MyState ~= SKILL_OBJECT_CMD_ST then SO_LEFT = true end
				local x = GetV(V_POSITION, MyID)
				if x > (SO_MAX_X or 0) then SO_MAX_X = x end
			end
		end,
		checks = {
			["the command state targets the player with the skill"] = function()
				return SO_STATE == SKILL_OBJECT_CMD_ST and SO_TARGET == 3002 and SO_SKILL == MH_GLANZEN_SPIES
			end,
			["the homunculus walks into range before casting"] = function() return (SO_MAX_X or 0) >= 103 end,
			["the skill is cast on the player"] = function()
				for _, c in ipairs(HarnessCasts) do
					if c.ok and c.kind == "obj" and c.name == "Glanzen Spies" and c.a == 3002 then
						return true
					end
				end
				return false
			end,
			["the command state ends"] = function() return SO_LEFT == true and MyState ~= SKILL_OBJECT_CMD_ST end,
		} },

	-- ATTACK_OBJECT_CMD: an explicit order to fight a monster the idle targeting would leave alone
	-- (passive, not attacking the owner). It also sets CommandedEnemy and bypasses KS protection.
	attack_object_command = { homuntype = 2, skills = {}, mobs = { {106,100} }, passive = true,
		minAttacks = 1, ticks = 60,
		afterLoad = function()
			local realAI = AI
			local issued = false
			AI = function(id)
				realAI(id)
				if not issued then
					issued = true
					OnATTACK_OBJECT_CMD(60001)
					OBJ_STATE, OBJ_ENEMY = MyState, MyEnemy
					OBJ_COMMANDED, OBJ_BYPASS = CommandedEnemy, BypassKSProtect
				end
			end
		end,
		checks = {
			["the ordered monster becomes the target"] = function()
				return OBJ_STATE == CHASE_ST and OBJ_ENEMY == 60001 and OBJ_COMMANDED == 60001
					and OBJ_BYPASS == 1
			end,
			["the homunculus reaches and attacks it"] = function()
				return (HarnessMob(60001).hitsTaken or 0) > 0
			end,
		} },

	-- CommandedFightStay: an ordered monster is fought until it dies even when the owner walks
	-- away. The owner leaves during the fight, so the AI() "too far from the owner" guard would
	-- pull the homunculus into FOLLOW_ST; the option exempts MyEnemy == CommandedEnemy.
	commanded_fight_stay = { homuntype = 2, skills = {}, mobs = { {103,100} }, passive = true,
		minAttacks = 1, ticks = 140, set = { CommandedFightStay = 1 },
		afterLoad = function()
			local realAI = AI
			local issued = false
			AI = function(id)
				realAI(id)
				if not issued then
					issued = true
					OnATTACK_OBJECT_CMD(60001)
				end
			end
		end,
		onTick = function(world, now, owner, homun)
			if now == 3000 then COMMANDED_ATTACKS = world[homun].attacks or 0 end
			-- the owner walks away while the ordered fight goes on
			if now > 3000 and now <= 7000 then world[owner].x = world[owner].x + 1 end
		end,
		checks = {
			["it was fighting the ordered monster before the owner left"] = function()
				return (COMMANDED_ATTACKS or 0) > 0
			end,
			["it keeps fighting with the owner far away"] = function()
				local h, o = HarnessMob(2001), HarnessMob(2000001)
				return (h.attacks or 0) > COMMANDED_ATTACKS + 4 and math.abs(o.x - h.x) > 14
					and MyEnemy == 60001
			end,
		} },

	-- The same order on a monster that is already far outside the move bounds. The stand-point
	-- calculation used to veto it ("Cannot attack this target"), so the command was useless: the
	-- owner can be weak and send the homunculus to fight away from him.
	commanded_fight_far = { homuntype = 2, skills = {}, mobs = { {119,100} }, passive = true,
		minAttacks = 1, ticks = 90, set = { CommandedFightStay = 1 },
		afterLoad = function()
			local realAI = AI
			local issued = false
			AI = function(id)
				realAI(id)
				if not issued then
					issued = true
					OnATTACK_OBJECT_CMD(60001)
				end
			end
		end,
		checks = {
			["the ordered monster far outside the bounds is reached and attacked"] = function()
				local h, o = HarnessMob(2001), HarnessMob(2000001)
				return (HarnessMob(60001).hitsTaken or 0) > 0 and MyEnemy == 60001
					and math.abs(o.x - h.x) > 14
			end,
		} },

	-- With CommandedFightStay = 0 the far order is refused, as before.
	commanded_fight_far_giveup = { homuntype = 2, skills = {}, mobs = { {119,100} }, passive = true,
		minAttacks = 0, ticks = 60, set = { CommandedFightStay = 0 },
		afterLoad = function()
			local realAI = AI
			local issued = false
			AI = function(id)
				realAI(id)
				if not issued then
					issued = true
					OnATTACK_OBJECT_CMD(60001)
				end
			end
		end,
		checks = {
			["without the option the far order is dropped"] = function()
				local h = HarnessMob(2001)
				return (HarnessMob(60001).hitsTaken or 0) == 0 and math.abs(h.x - 101) <= 2
			end,
		} },

	-- Same fight with CommandedFightStay = 0: when the owner gets out of the move bounds the
	-- fight is dropped and the homunculus follows the owner again.
	commanded_fight_giveup = { homuntype = 2, skills = {}, mobs = { {103,100} }, passive = true,
		minAttacks = 1, ticks = 140, set = { CommandedFightStay = 0 },
		afterLoad = function()
			local realAI = AI
			local issued = false
			AI = function(id)
				realAI(id)
				if not issued then
					issued = true
					OnATTACK_OBJECT_CMD(60001)
				end
			end
		end,
		onTick = function(world, now, owner, homun)
			if now == 3000 then COMMANDED_ATTACKS = world[homun].attacks or 0 end
			if now == 5000 then COMMANDED_ATTACKS_LATE = world[homun].attacks or 0 end
			if now > 3000 and now <= 7000 then world[owner].x = world[owner].x + 1 end
		end,
		checks = {
			["it fought while the owner was close"] = function() return (COMMANDED_ATTACKS or 0) > 0 end,
			["the fight is dropped and it follows the owner"] = function()
				local h, o = HarnessMob(2001), HarnessMob(2000001)
				return (h.attacks or 0) == COMMANDED_ATTACKS_LATE and math.abs(o.x - h.x) <= 4
			end,
		} },

	-- MoveSticky: the move command pins the homunculus around the cell where it arrived. With
	-- MoveStickyFight = 0 it stays out of the fight even with a monster attacking the owner next
	-- to it, and no idle walk drags it back to the owner.
	move_sticky_hold = { homuntype = 2, skills = {}, mobs = { {112,100} },
		minAttacks = 0, ticks = 100,
		set = { MoveSticky = 1, MoveStickyFight = 0, UseIdleWalk = 4 },
		afterLoad = function()
			local realAI = AI
			local moved = false
			AI = function(id)
				realAI(id)
				if not moved then
					moved = true
					OnMOVE_CMD(105, 100)
				end
				if ReturnToMoveHold == 1 and StickyX == 105 then STICKY_PINNED = true end
				local x, y = GetV(V_POSITION, MyID)
				if STICKY_PINNED and (x ~= 105 or y ~= 100) then STICKY_MOVED = true end
			end
		end,
		checks = {
			["the move command pins the homunculus on the cell"] = function() return STICKY_PINNED == true end,
			["MoveStickyFight = 0 keeps it out of the fight and on the cell"] = function()
				return (HarnessMob(2001).attacks or 0) == 0 and STICKY_MOVED ~= true
					and MyState == IDLE_ST
			end,
		} },

	-- MoveStickyFight = 1: it engages the monster from the pin, walks back to the cell when the
	-- fight ends, and a second move command releases the pin.
	move_sticky_fight = { homuntype = 2, skills = {}, mobs = { {112,100} },
		minAttacks = 1, ticks = 150,
		set = { MoveSticky = 1, MoveStickyFight = 1, UseIdleWalk = 4 },
		afterLoad = function()
			local realAI = AI
			AI = function(id)
				realAI(id)
				local now = GetTick()
				if now == 1000 then
					OnMOVE_CMD(105, 100)
				elseif now == 5000 then
					STICKY_ATTACKS = HarnessMob(2001).attacks or 0
					-- the monster walks out of sight: the fight ends and the pin takes over again
					local m = HarnessMob(60001)
					m.x, m.y = 140, 100
				elseif now == 9000 then
					OnMOVE_CMD(107, 100)
				end
				local x = GetV(V_POSITION, MyID)
				if STICKY_ATTACKS and now > 5000 and now < 9000 and MyState == IDLE_ST
					and math.abs(x - 105) <= 3 then
					STICKY_BACK = true
				end
				if STICKY_ATTACKS and ReturnToMoveHold == 0 and StickyX == 0 then UNPINNED = true end
			end
		end,
		checks = {
			["with MoveStickyFight = 1 it fights from the pin"] = function()
				return (STICKY_ATTACKS or 0) > 0
			end,
			["it walks back to the sticky cell after the fight"] = function()
				return STICKY_BACK == true
			end,
			["a second move command releases the pin"] = function() return UNPINNED == true end,
		} },

	-- FOLLOW_CMD_ST friending (StandbyFriending): while the owner sits, a player one cell to the
	-- right joins MyFriends (FRIEND_CIRCLE_ST) and one to the left leaves it (FRIEND_CROSS_ST).
	-- The command state is set before the first tick, so idle targeting never runs.
	follow_friending = { homuntype = 2, skills = {}, mobs = {}, passive = true,
		minAttacks = 0, ticks = 140, set = { UseIdleWalk = 0, StandbyFriending = 1, FollowStayBack = 2 },
		player = { id = 3003, x = 101, y = 100 },
		afterLoad = function()
			OnFOLLOW_CMD()
			local realAI = AI
			local followAgain = false
			AI = function(id)
				realAI(id)
				if MyFriends[3003] == 1 then FRIEND_ADDED = true end
				if MyState == FRIEND_CIRCLE_ST then FRIEND_CIRCLE = true end
				if FRIEND_ADDED and MyFriends[3003] == nil then FRIEND_REMOVED = true end
				if MyState == FRIEND_CROSS_ST then FRIEND_CROSS = true end
				-- the circle walk ends in IDLE_ST; follow again so the removal can be scanned
				if GetTick() >= 6400 and not followAgain then
					followAgain = true
					OnFOLLOW_CMD()
				end
			end
		end,
		onTick = function(world, now, owner)
			-- the homunculus got out of the way first (OnMOVE_CMD in the first tick)
			if now == 2000 then world[owner].motion = MOTION_SIT end
			if now == 6400 then world[3003].x, world[3003].y = 99, 100 end
		end,
		checks = {
			["a player to the right of the sitting owner is friended"] = function()
				return FRIEND_ADDED == true and FRIEND_CIRCLE == true
			end,
			["a player to the left is removed from the friend list"] = function()
				return FRIEND_REMOVED == true and FRIEND_CROSS == true
			end,
		} },

	-- Spear mercenary: AttackRange() reports 2 for LANCER01..10, so it must attack from two cells
	-- without closing to one, and use its spear skill from there.
	mercenary_lancer = { merc = { mertype = 11 }, skills = { "ML_PIERCE:1" }, mobs = { {105,100} },
		minAttacks = 1, ticks = 60, expect = { "Pierce" },
		checks = {
			["the spear type reports attack range 2"] = function() return AttackRange(MyID, 0, nil) == 2 end,
			["it attacks from two cells"] = function()
				local h, m = HarnessMob(2001), HarnessMob(60001)
				return (m.hitsTaken or 0) > 0 and math.abs(h.x - m.x) == 2
			end,
		} },

	-- Mercenary buffs (the path had no coverage): an ARCHER03 has Weapon Quicken, so with
	-- UseOffensiveBuff = 1 (Idle) it must cast it on itself while idling.
	mercenary_quicken = { merc = { mertype = 3 }, skills = { "MER_QUICKEN:1" }, mobs = {},
		passive = true, minAttacks = 0, ticks = 40,
		set = { UseOffensiveBuff = 1, UseDefensiveBuff = 0 },
		expect = { "Weapon Quicken" } },

	-- Mercenary defensive buff: LANCER05 has Guard (Autoguard); with UseDefensiveBuff = 1 (Idle)
	-- it must cast it on itself.
	mercenary_guard = { merc = { mertype = 15 }, skills = { "ML_AUTOGUARD:3" }, mobs = {},
		passive = true, minAttacks = 0, ticks = 40,
		set = { UseDefensiveBuff = 1, UseOffensiveBuff = 0 },
		expect = { "Guard" } },

	-- Mercenary Provoke on the owner: SWORDMAN02 has it; UseProvokeOwner = 1 (Idle) makes the AI
	-- walk into range (the owner is adjacent) and cast it on the owner, not on itself.
	mercenary_provoke = { merc = { mertype = 22 }, skills = { "MER_PROVOKE:5" }, mobs = {},
		passive = true, minAttacks = 0, ticks = 40,
		set = { UseProvokeOwner = 1, UseOffensiveBuff = 0, UseDefensiveBuff = 0 },
		expect = { "Provoke" },
		checks = {
			["Provoke is cast on the owner"] = function()
				for _, c in ipairs(HarnessCasts) do
					if c.name == "Provoke" and c.ok and c.a == 2000001 then return true end
				end
				return false
			end,
		} },

	-- Mercenary Sacrifice: LANCER03 has it; UseSacrificeOwner = 1 casts it on the owner.
	mercenary_sacrifice = { merc = { mertype = 13 }, skills = { "ML_DEVOTION:1" }, mobs = {},
		passive = true, minAttacks = 0, ticks = 40,
		set = { UseSacrificeOwner = 1, UseOffensiveBuff = 0, UseDefensiveBuff = 0 },
		expect = { "Sacrifice" },
		checks = {
			["Sacrifice is cast on the owner"] = function()
				for _, c in ipairs(HarnessCasts) do
					if c.name == "Sacrifice" and c.ok and c.a == 2000001 then return true end
				end
				return false
			end,
		} },

	-- AutoSkillLimit: a global cap on the offensive skills used on one target (the tactic still
	-- applies on top). The mercenary keeps normal-attacking but stops spending SP on skills.
	mercenary_skill_limit = { merc = { mertype = 21 }, skills = { "MS_BASH:1" }, mobs = single,
		minAttacks = 1, ticks = 80, set = { AutoSkillLimit = 1 },
		checks = {
			["one skill on the target, then normal attacks"] = function()
				local n = 0
				for _, c in ipairs(HarnessCasts) do if c.name == "Bash" then n = n + 1 end end
				return n == 1
			end,
		} },

	mercenary_skill_unlimited = { merc = { mertype = 21 }, skills = { "MS_BASH:1" }, mobs = single,
		minAttacks = 1, ticks = 80, expect = { "Bash" },
		checks = {
			["with the default (0) the skill is repeated"] = function()
				local n = 0
				for _, c in ipairs(HarnessCasts) do if c.name == "Bash" then n = n + 1 end end
				return n > 1
			end,
		} },

	-- Mercenaries run a separate AI state (AI_M.lua, M_Config.lua, M_Tactics.lua) that had no
	-- behavioral coverage at all: at least chase and hit a monster attacking the owner.
	mercenary_attacks = { merc = { mertype = 21 }, skills = { "MS_BASH:1", "MER_DECAGI:1" },
		mobs = single, minAttacks = 1, ticks = 60, expect = { "Bash" },
		checks = {
			["the mercenary type is detected at init"] = function() return MercType == SWORDMAN01 end,
			["the mercenary chases and attacks the owner's attacker"] = function()
				return (HarnessMob(60001).hitsTaken or 0) > 0 and MyEnemy == 60001
			end,
			["it is not mistaken for a homunculus"] = function() return IsHomun(MyID) == 0 end,
		} },
}

-- Eleanor benchmark scenarios (not part of the default run: they last 180 simulated seconds).
-- They mirror the test server's passive benchmark (azzy_training.txt): a stationary Neutral
-- dummy with 0 DEF/MDEF/FLEE, 180 s, no SP refill, and the max-level Eleanor of
-- fixtures/homun_stats.lua. Run them with tools/harness/eleanor_bench.py.
--   swingMs 129:     normal attacks: 11,500 DPS in the measured sessions without skills is ~7.8 swings/s
--                    at 1,481 damage (the ASPD cap would allow 10/s)
--   castPauseMs 550: with Sonic Claw at ~0.9 casts/s she swung only ~3.9 times/s (875,619 normal
--                    attack damage over 150 s), half of the idle rate, so each cast costs ~0.55 s
--                    of swinging. Both are derived from the benchmark, not from the server code.
--                    ELEANOR_SWING_MS / ELEANOR_CAST_PAUSE_MS override them
--   spregen 22:      SP regeneration measured in the Sonic Claw sessions (20.2 and 22.8 SP/s)
--   incomingHitMs 2000: the attacker dummy (ATK 500, one attack per 2 s) that grappling needs
-- Configurations follow Report-AzzyBench.py: style x which new skills are enabled, plus the
-- Sonic Claw-only setup used for the isolated spam test and a no-skill baseline.
local ELEANOR_BENCH = {
	["attack_only"] = { skills = { UseEleanorBlazingAndFurious = 0, UseEleanorTheOneFighterRises = 0 }, combos = false, noSonic = true },
	["sonic_only"] = { skills = { UseEleanorBlazingAndFurious = 0, UseEleanorTheOneFighterRises = 0 }, combos = false },
	["fighting_none"] = { skills = { UseEleanorBlazingAndFurious = 0, UseEleanorTheOneFighterRises = 0 }, combos = true },
	["fighting_blazing"] = { skills = { UseEleanorBlazingAndFurious = 1, UseEleanorTheOneFighterRises = 0 }, combos = true },
	["fighting_fighter"] = { skills = { UseEleanorBlazingAndFurious = 0, UseEleanorTheOneFighterRises = 1 }, combos = true },
	["fighting_both"] = { skills = { UseEleanorBlazingAndFurious = 1, UseEleanorTheOneFighterRises = 1 }, combos = true },
	["grappling_none"] = { skills = { UseEleanorBlazingAndFurious = 0, UseEleanorTheOneFighterRises = 0 }, combos = true, grappling = true },
	["grappling_blazing"] = { skills = { UseEleanorBlazingAndFurious = 1, UseEleanorTheOneFighterRises = 0 }, combos = true, grappling = true },
	["grappling_fighter"] = { skills = { UseEleanorBlazingAndFurious = 0, UseEleanorTheOneFighterRises = 1 }, combos = true, grappling = true },
	["grappling_both"] = { skills = { UseEleanorBlazingAndFurious = 1, UseEleanorTheOneFighterRises = 1 }, combos = true, grappling = true },
}
for name, cfg in pairs(ELEANOR_BENCH) do
	local set = { AutoSkillDelay = tonumber(os.getenv("ELEANOR_SKILL_DELAY") or "") or 0, SphereTrackInterval = 200,
		EleanorDoNotSwitchMode = 1, AutoComboMode = cfg.combos and 2 or 0, AutoComboSpheres = 3,
		UseEleanorSonicClaw = cfg.noSonic and 0 or 1 }
	for k, v in pairs(cfg.skills) do set[k] = v end
	-- the combo starters of the chosen style only; Sonic Claw only has none of them
	local grapple = cfg.combos and cfg.grappling and 1 or 0
	set.UseEleanorTinderBreaker, set.UseEleanorCBC, set.UseEleanorEQC = grapple, grapple, grapple
	SCENARIOS["eleanor_bench_" .. name] = { homuntype = 52, skills = ELEANOR_SKILLS, mobs = single,
		private = true, passive = true, sp = 3381, spregen = 22, ticks = 1800,
		swingMs = tonumber(os.getenv("ELEANOR_SWING_MS") or "") or 129, attackMotion = 100,
		castPauseMs = tonumber(os.getenv("ELEANOR_CAST_PAUSE_MS") or "") or 550,
		incomingHitMs = cfg.grappling and 2000 or nil, startStyle = cfg.grappling and "grappling" or nil,
		minAttacks = 0, maxRefused = 1000, set = set }
end

-- Benchmark of a Homunculus S against a zero-defense Neutral dummy (or a pack of five), for
-- comparing configurations: tools/harness/homun_bench.py. Everything comes from the environment,
-- so the scenario table stays fixed:
--   HBENCH_SET "AutoMobCount=2,UseEiraTwisterCutter=0"   config overrides
--   HBENCH_MOBS 1 to 5 monsters      HBENCH_SECONDS 180      HBENCH_SPREGEN SP per second      HBENCH_CAST_RATIO
local HOMUN_BENCH = {
	["eira"] = { 48, EIRA_SKILLS, 6334 },
	["bayeri"] = { 49, BAYERI_SKILLS, 9221 },
	["sera"] = { 50, SERA_SKILLS, 9707 },
	["dieter"] = { 51, DIETER_SKILLS, 14814 },
	-- the Eleanor extras are the calibration of eleanor_bench_* above (swing rate, SP regeneration)
	["eleanor"] = { 52, ELEANOR_SKILLS, 3381, spregen = 22, swingMs = 129, castPauseMs = 550, attackMotion = 100,
		set = { SphereTrackInterval = 200 } },
}
for name, h in pairs(HOMUN_BENCH) do
	local set = {}
	for key, value in pairs(h.set or {}) do set[key] = value end
	for key, value in (os.getenv("HBENCH_SET") or ""):gmatch("(%w+)=([%w%.%-]+)") do set[key] = tonumber(value) end
	-- HBENCH_DEF / HBENCH_MDEF: hard DEF and MDEF of the dummies (default 0)
	local over = { def = tonumber(os.getenv("HBENCH_DEF") or ""), mdef = tonumber(os.getenv("HBENCH_MDEF") or "") }
	local benchMobs = {}
	for i, m in ipairs({ unpack(cluster, 1, math.min(math.max(tonumber(os.getenv("HBENCH_MOBS") or "") or 1, 1), #cluster)) }) do
		benchMobs[i] = { m[1], m[2], nil, over }
	end
	SCENARIOS["hbench_" .. name] = { homuntype = h[1], skills = h[2],
		mobs = benchMobs,
		private = true, passive = true, sp = h[3], spregen = tonumber(os.getenv("HBENCH_SPREGEN") or "") or h.spregen or 60,
		swingMs = h.swingMs, castPauseMs = h.castPauseMs, attackMotion = h.attackMotion,
		ticks = (tonumber(os.getenv("HBENCH_SECONDS") or "") or 180) * 10,
		castRatio = tonumber(os.getenv("HBENCH_CAST_RATIO") or "") or 1,
		-- the AI knows the dummy as a Poring (Water): show it the Neutral element the damage model uses,
		-- or fire skills would count the monsters at half weight
		afterLoad = function()
			if MobInfo and MobInfo[1002] then
				local info = {}
				for i, v in ipairs(MobInfo[1002]) do info[i] = v end
				info[2] = 0
				info[7], info[8] = over.def or 0, over.mdef or 0
				MobInfo[1002] = info
			end
		end,
		minAttacks = 0, maxRefused = 1000, set = set }
end
