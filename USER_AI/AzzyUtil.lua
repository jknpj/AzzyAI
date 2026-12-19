-------------------------------
-- This file is part of AzzyAI 1.55
-- If you want to use these functions in your own AI
-- it is reccomended that you use the seperately available
-- version, which does not utilize AAI-specific systems. 
-- Written by Dr. Azzy of iRO Chaos
AUVersion="2.2"
-------------------------------

-- Empties a per-tick table without allocating a new one (keeps GC pressure down).
function ClearTable(t)
	if t == nil then return end
	for k in pairs(t) do t[k] = nil end
end

-- TakenCells is keyed by cell; coordinates fit well inside [-2048, 2047] on every map.
function CellKey(x, y)
	return (x + 2048) * 4096 + (y + 2048)
end




--[[
USAGE NOTES


HPPercent(id)
SPPercent(id)
Returns the current hp or sp of id as a percentage. This only works on things which the player can see the hp/sp of, obviously.

Closer(id,x,y)
Returns coordinants of a location 1 cell closer to actor (id) 

ClosestR(id1,id2,range)
Returns coordinants of the cell within <range> cells of <id2> that is closest to <id1>.
Intended for targeting of ranged skills.

BetterMoveToOwner(mercid,range)
Moves to the closest sell withing range cells of the owner. 

IsNotKS(id)
Returns 1 if attacking monster (id) would be a KS, 0 otherwise. 

IsFriend(id)
Returns 1 if (id) is the owner or a friend. 

@@@@@@@@@@@@@@@@@@@@@@@@@
@@@ Monster Functions @@@
@@@@@@@@@@@@@@@@@@@@@@@@@

GetMobCount(id,range,[id2])
Returns the number of monsters within range cells of the actor id, and the number of said monsters which are currently targeting id. If id2 is specified, monsters which are targeting id2 will also be included in the second value returned. 
Useful for deciding whether to use anti-mob skills.
ex:
local mobcount,aggrocount = GetMobCount(MyID,1,OwnerID)

GetBestBrandishTarget(id)
Returns the id of the best monster adjacent to the mercenary to use brandish spear on (that is, the target that will result in the most monsters being hit). 
Assumes level 1 brandish area. 

ex:
SkillObject(MyID,MySkillLevel,ML_BRANDISH,GetBestBrandishTarget(MyID))


@@@@@@@@@@@@@@@@@@@@@@@
@@@ Skill Functions @@@
@@@@@@@@@@@@@@@@@@@@@@@

GetAtkSkill(id)
Returns a list containing skill id, skill level of the mercenary's single target offencive skill. Crash is not returned in this list, because the damage output spamming crash is lower than the damage output from using normal attacks. 

ex: 
local skill,level= GetAtkSkill(MyID)

GetMobSkill(merctype)
As GetAtkSkill() only for antimob skills

ex
local skill,level = GetMobSkill(MyID)

GetQuickenSkill(id)
Returns a list containing the ID of the weapon quicken skill posessed by the mercenary and the skill level

ex
local skill,level = GetQuickenSkill(MyID)

GetGuardSkill(id)
As GetQuickenSkill() only returns the ID of the guard or parry skill posessed by the mercenary. 

GetSacrificeSkill(id)
As GetQuickenSkill() only returns the ID and other perameters for the Sacrifice (aka Devotion) skill posessed by the mercenary.

GetProvokeSkill(id)
As GetQuiceknSkill() only returns the ID and other perameters for the Provoke skill posessed by the mercenary. 

GetPushbackSkill(id)
As GetMobSkill() only returns the ID and other perameters for the pushback skill (arrow repel or skid trap) posessed by the mercenary

--]]--


--#########################
--### Tactics Functions ###
--######################### 

-- Resolved tactic values for the rest of the AI() call. Tactics only depend on the actor's class
-- and on the monster database, both fixed within one tick; AI() empties the cache every tick.
-- Flat key m * 32 + t (tactic indexes are 1..13): one table lookup and no nested table per actor
-- on the cache-miss path.
TactValueCache = {}

-- AutoSkillLimit: how many offensive skills may be used on one target, on top of the tactic.
-- The count is per target and survives the chase/attack state changes (MySkillUsedCount is reset
-- with the state, so it cannot be the one used here). 0 = no cap.
SkillUsedOnTarget, SkillOnTarget = 0, nil

function CapSkillTactic(tact_skill, target)
	if target ~= nil and target ~= SkillOnTarget then
		SkillOnTarget, SkillUsedOnTarget = target, 0
	end
	if AutoSkillLimit ~= nil and AutoSkillLimit > 0 and SkillUsedOnTarget >= AutoSkillLimit then
		return 0 -- SKILL_NEVER: this target has spent its skills
	end
	return tact_skill
end

function NoteSkillUsed(target)
	if target ~= nil and target ~= SkillOnTarget then
		SkillOnTarget, SkillUsedOnTarget = target, 0
	end
	SkillUsedOnTarget = SkillUsedOnTarget + 1
end

function 	GetTact(t,m)
	local x
	if m==nil then
		if TraceAIEnabled ~= 0 then TraceAI("GetTact: Error - nil target") end
		logappend("AAI_ERROR","GetTact: Error - nil target")
		return 0
	end
	if t==nil then
		if TraceAIEnabled ~= 0 then TraceAI("GetTact: Error - nil tactic target:"..m) end
		logappend("AAI_ERROR","request for tactic type nil target:"..m)
	end
	-- resolved value already computed in this AI() call (TACT_CHASE depends on the clock, never cached)
	if t ~= nil and t ~= TACT_CHASE then
		x = TactValueCache[m * 32 + t]
		if x ~= nil then
			return x
		end
	end
	if (IsPlayer(m)==1) then
		local v
		if (PVPmode~=0) then
			if TraceAIEnabled ~= 0 then TraceAI("GetTact: Returning pvp tactic") end
			v = GetPVPTact(t,m)
		else
			v = 0
		end
		if t ~= nil and t ~= TACT_CHASE then
			TactValueCache[m * 32 + t] = v
		end
		return v
	end
	-- The tactic row only depends on the actor's class, which can't change within one AI() call.
	-- AI() empties TactRowCache at the start of every tick.
	local temp = TactRowCache and TactRowCache[m]
	local e = 0
	if temp == nil then
		if MyHomunType == nil then -- mercenary AI: class comes from MobID, not the client
			if (MobID[m]==nil) then
				e=GetClass(m)
			else
				e=MobID[m]
			end
		else
			e=GetActorClass(m)
		end
		temp=GetMyTact(e)
		if (temp==nil) then
			if (e >= 1324 and e <= 1363) or (e >= 1938 and e <=1946) then
				temp=GetMyTact(13) -- treasure chest
			end
			if temp==nil then
				temp=GetMyTact(0)
			end
		end
		if TactRowCache then
			TactRowCache[m] = temp
		end
	end
	if (temp[t]==nil) then
		temp=GetMyTact(0)
		if TraceAIEnabled ~= 0 then TraceAI("GetTact: Undefined tactic "..t.." for actor: "..m.." using default instead") end
	end
	x=temp[t]
	if (x==nil) then
		logappend("AAI_ERROR","Default tactic "..t.." is undefined - Please review and correct tactics file or restore default tactics file")
		return 0
	else
		x = MobInfoTact(t, x, m)
		if t==TACT_SP and x==-1 then
			x = AttackSkillReserveSP
		elseif t==TACT_CHASE then
			--TraceAI("TactChase called"..GetV(V_SP,MyID).." "..ChaseSPPauseSP.." "..GetTick().." "..math.max(LastMovedTime,LastSPTime).." "..(5000-ChaseSPPauseTime))
			if GetV(V_SP,MyID) < ChaseSPPauseSP and (GetTick() - math.max(LastMovedTime,LastSPTime)) > (5000-ChaseSPPauseTime) then 
				if ((ChaseSPPause==1 and x~=CHASE_ALWAYS) or x==CHASE_CLEVER) then
					if TraceAIEnabled ~= 0 then TraceAI("Cleverchase activated: "..m.." ("..e..") ".." LastTick "..math.max(LastMovedTime,LastSPTime)) end
					return 1
				end
			end
			if x==CHASE_ALWAYS then
				return 0
			elseif x==CHASE_NEVER then
				return 1
			else
				return DoNotChase
			end
		end
		if t ~= TACT_CHASE then
			TactValueCache[m * 32 + t] = x
		end
		return x
	end
end

function GetMyTact(m)
	return MyTact[m]
end

--########################
--### Monster database ###
--########################
-- MobInfo.lua (generated from rAthena's mob_db by tools/harness/rathena_sync.py):
--   MobInfo[class] = {race, element, element level, size, flags}
--   ElementFix[element level][attack element][defense element] = damage %
--   SkillElement[skill] = element of a damaging skill
-- Homunculi read a monster's class with GetV(V_HOMUNTYPE); mercenaries only know it from MobID files.
MOB_FLAG_BOSS	= 1	-- boss protocol (MVPs and mini-bosses)
MOB_FLAG_MVP	= 2
MOB_FLAG_PLANT	= 4	-- takes 1 damage from everything (plants, mushrooms)
MOB_FLAG_IMMOBILE = 8	-- never chases (Ai 06, 10, 11)
MobInfoCache = {}
ActorClassCache = {}

-- A homunculus' view of an actor's class (monster ID), read once per AI() call and shared by
-- GetTact and GetMobInfo; AI() empties ActorClassCache at the start of every tick.
function GetActorClass(id)
	local class = ActorClassCache[id]
	if class == nil then
		class = GetV(V_HOMUNTYPE, id)
		ActorClassCache[id] = class
	end
	return class
end

function GetMobInfo(id)
	if MobInfo == nil or UseMobInfo == 0 or id == nil or id == 0 then
		return nil
	end
	local info = MobInfoCache[id]
	if info == nil then
		local class
		if IsHomun(MyID) == 1 then
			class = GetActorClass(id)
		else
			class = MobID[id]
		end
		info = (class and MobInfo[class]) or false
		MobInfoCache[id] = info
	end
	return info or nil
end

function HasMobFlag(info, flag)
	return info ~= nil and math.floor(info[5] / flag) % 2 == 1
end

function IsPlantMob(id)
	return HasMobFlag(GetMobInfo(id), MOB_FLAG_PLANT)
end

-- Distance at which monster id makes us kite. KiteByRange=1 uses its real attack range (MobInfo):
-- a melee monster (range 1) keeps the configured threshold, a ranged one starts earlier and an
-- immobile one only matters inside its range. Returns nil when we couldn't get out of its range
-- within KiteBounds, because running would only get us shot in the back.
function KiteThresholdFor(id, base)
	if KiteByRange ~= 1 then
		return base
	end
	local info = GetMobInfo(id)
	local range = info and info[6]
	if range == nil then
		return base
	end
	if range >= KiteBounds then
		return nil
	end
	if HasMobFlag(info, MOB_FLAG_IMMOBILE) then
		return range
	end
	return base + range - 1
end

-- 2 = MVP, 1 = other boss-protocol monster, 0 = neither or unknown
function GetBossLevel(id)
	local info = GetMobInfo(id)
	if HasMobFlag(info, MOB_FLAG_MVP) then
		return 2
	elseif HasMobFlag(info, MOB_FLAG_BOSS) then
		return 1
	end
	return 0
end

-- % of a skill's damage that the target takes because of its element (100 when unknown)
function SkillElementRate(skill, target)
	local element = SkillElement and SkillElement[skill]
	local info = GetMobInfo(target)
	if element == nil or info == nil or ElementFix == nil then
		return 100
	end
	local byLevel = ElementFix[info[3]]
	local row = byLevel and byLevel[element]
	return (row and row[info[2]]) or 100
end

-- False when the target's element shrugs off the skill (less than SkillElementMinRate % of the
-- damage; immune or healed counts as 0), so the AI attacks normally or picks another skill.
function SkillElementOK(skill, target)
	if UseMobInfo == 0 then
		return true
	end
	local rate = SkillElementRate(skill, target)
	return rate > 0 and rate >= (SkillElementMinRate or 0)
end

-- How much monster k counts toward an area skill: its tactics weight times the share of damage
-- its element lets through (Fire 2 vs fire = 0, Earth 2 = 1.75). Monsters below
-- SkillElementMinRate count 0, so packs of mixed elements are judged by who actually gets hurt.
function AoEMobWeight(skill, k)
	local weight = GetTact(TACT_WEIGHT, k)
	if skill == nil or UseMobInfo == 0 or SkillElement == nil or SkillElement[skill] == nil then
		return weight
	end
	if not SkillElementOK(skill, k) then
		return 0
	end
	return weight * SkillElementRate(skill, k) / 100
end

-- Element check of an attack skill: single-target skills look at the target; area skills pass
-- when the area around the target would be hurt enough, even if the target itself is immune.
function SkillElementOKFor(skill, target)
	if SkillElementOK(skill, target) then
		return true
	end
	if UseMobInfo == 0 or GetSkillAoESize(skill, 1) == nil then
		return false
	end
	local level = SkillList[MyHomunType] and SkillList[MyHomunType][skill] or 1
	return GetMobCount(skill, level, target, 1) >= (AutoMobCount or 1)
end

-- Tactic changes from the monster database, applied on top of the tactics file:
--   MVPs: AttackMVPs = 1 turns "react" tactics into attacking ones, so the homunculus engages them
--   non-MVPs: AttackOnlyMVPs = 1 makes them react-only, 2 ignores them completely (TACT_IGNORE)
--   bosses: attacking tactics become "react" ones (BossAggro: 1 = MVPs, 2 = all bosses)
--   plants: no skills (PlantSkills = 0) and no weight in AoE counts, since they take 1 damage
REACT_FOR_ATTACK = {}
ATTACK_FOR_REACT = {}
function MobInfoTact(t, x, m)
	if UseMobInfo == 0 or MobInfo == nil then
		return x
	end
	if t == TACT_BASIC then
		local boss = GetBossLevel(m)
		if boss >= 2 and AttackMVPs == 1 then
			return ATTACK_FOR_REACT[x] or x
		end
		if boss < 2 and x ~= TACT_IGNORE and AttackOnlyMVPs ~= nil and AttackOnlyMVPs > 0 then
			if AttackOnlyMVPs >= 2 then
				return TACT_IGNORE
			end
			return REACT_FOR_ATTACK[x] or x
		end
		if BossAggro ~= nil and BossAggro > 0 and x ~= TACT_IGNORE and boss >= 3 - BossAggro then
			return REACT_FOR_ATTACK[x] or x
		end
	elseif (t == TACT_SKILL or t == TACT_WEIGHT) and PlantSkills == 0 and IsPlantMob(m) then
		return 0
	end
	return x
end
ATTACK_FOR_REACT[TACT_REACT_L] = TACT_ATTACK_L
ATTACK_FOR_REACT[TACT_REACT_M] = TACT_ATTACK_M
ATTACK_FOR_REACT[TACT_REACT_H] = TACT_ATTACK_H
REACT_FOR_ATTACK[TACT_ATTACK_L] = TACT_REACT_L
REACT_FOR_ATTACK[TACT_ATTACK_M] = TACT_REACT_M
REACT_FOR_ATTACK[TACT_ATTACK_H] = TACT_REACT_H
REACT_FOR_ATTACK[TACT_SNIPE_L] = TACT_REACT_L
REACT_FOR_ATTACK[TACT_SNIPE_M] = TACT_REACT_M
REACT_FOR_ATTACK[TACT_SNIPE_H] = TACT_REACT_H
REACT_FOR_ATTACK[TACT_ATK_L_REACT_M] = TACT_REACT_M
REACT_FOR_ATTACK[TACT_ATTACK_LAST] = TACT_REACT_L
REACT_FOR_ATTACK[TACT_ATTACK_TOP] = TACT_REACT_H

function	GetPVPTact(t,m)
	local x
	local class
	local e = ENEMY
	if IsMonster(m)==0 then
		if TraceAIEnabled ~= 0 then TraceAI("pvp tact lookup on ally") end
		e= ALLY
	end
	if (MyPVPTact[m]~=nil) then
		e = m
	elseif (MyFriends[m]~=nil) then
		e = MyFriends[m]
	end
	if IsHomun(MyID)==1 then
		class=GetV(V_HOMUNTYPE,m)
	end
	if MyPVPTact[m]~=nil then
		x=MyPVPTact[m][t]
	elseif e~=ALLY and class~=nil then 
		if MyPVPTact[class] ~=nil then
			x=MyPVPTact[class][t]
		end
	elseif MyFriends[e]==nil then
		x=MyPVPTact[e][t]
	end
	if x==nil then
		x=MyPVPTact[0][t]
	end
	if (x==nil) then
		if TraceAIEnabled ~= 0 then TraceAI("ERROR: Default PVP tactic "..t.." is undefined!") end
		logappend("AAI_ERROR","Default PVP tactic "..t.." is undefined! Please correct your PVP tactics file")
		return 0
	else	
	if TraceAIEnabled ~= 0 then TraceAI("pvp TL on P "..m.."IsMonster "..IsMonster(m).." type "..e.." for tactic "..t.." returning "..x) end
		return x
	end
end

-- Extra lines for AAIStartH.txt / AAIStartM.txt, so a user can see which code and logs are active
function StartupDiagnostics()
	local logs = {}
	for name, on in pairs(LogEnable or {}) do
		if on == 1 then logs[#logs + 1] = name end
	end
	table.sort(logs)
	return "\nRelease: "..tostring(CVersion)
		.."\nBuild: main (self-target fix, targeting log)"
		.."\nServerType: "..tostring(ServerType).." (auto-detect "..tostring(AutoDetectServerType)..")"
		.."\nLogs enabled: "..(#logs > 0 and table.concat(logs, ", ") or "none")
		.."\nMonster database (MobInfo.lua): "..(MobInfo ~= nil and "loaded" or "missing")
			.." (UseMobInfo "..tostring(UseMobInfo)..", BossAggro "..tostring(BossAggro)..")"
		.."\nLogs are written to: the RO client folder (next to this file)"
end

function LogTargetingSnapshot(actors)
	if LogEnable["AAI_TARGETING"] ~= 1 then
		return
	end
	local now = GetTick()
	if LastTargetingLogTick and now >= LastTargetingLogTick and now - LastTargetingLogTick < 5000 then
		return
	end
	LastTargetingLogTick = now
	local monsters, targets = 0, 0
	for _ in pairs(Monsters) do monsters = monsters + 1 end
	for _ in pairs(Targets) do targets = targets + 1 end
	local lines = {
		"Snapshot tick="..now.." homun="..tostring(MyID).." owner="..tostring(OwnerID)
			.." state="..tostring(MyState).." enemy="..tostring(MyEnemy)
			.." ServerType="..tostring(ServerType).." actors="..#actors.." monsters="..monsters.." targets="..targets,
		"Thresholds MagicNumber="..tostring(MagicNumber).." MagicNumber2="..tostring(MagicNumber2)
			.." MagicNumber3="..tostring(MagicNumber3),
		"Settings SuperPassive="..tostring(SuperPassive).." ShouldStandby="..tostring(ShouldStandby)
			.." StickyStandby="..tostring(StickyStandby).." HP="..HPPercent(MyID).." AggroHP="..tostring(AggroHP)
			.." SP="..SPPercent(MyID).." AggroSP="..tostring(AggroSP)
			.." aggroDistance="..GetAggroDist().." moveBounds="..GetMoveBounds()
			.." DoNotAttackMoving="..tostring(DoNotAttackMoving).." UseSkillOnly="..tostring(UseSkillOnly),
	}
	local logged = 0
	for _, id in ipairs(actors) do
		if id ~= MyID and id ~= OwnerID then
			if logged == 20 then
				lines[#lines + 1] = "Remaining actors omitted (20-actor limit)"
				break
			end
			local monster = IsMonster(id)
			local x, y = GetV(V_POSITION, id)
			local detail = "Actor "..id.." nativeMonster="..tostring(monster).." player="..IsPlayer(id)
				.." class="..tostring(GetV(V_HOMUNTYPE, id)).." pos="..x..","..y
				.." motion="..tostring(GetV(V_MOTION, id)).." target="..tostring(GetV(V_TARGET, id))
				.." inTargets="..tostring(Targets[id] ~= nil).." ownerDistance="..GetDistanceA(OwnerID, id)
				.." unreachable="..tostring(Unreachable[id])
			if monster == 1 then
				detail = detail.." tactic="..GetTact(TACT_BASIC, id).." KS="..GetKSReason(MyID, id)
			end
			lines[#lines + 1] = detail
			logged = logged + 1
		end
	end
	logappend("AAI_TARGETING", table.concat(lines, "\n"))
end

function ApplyServerType()
	if ServerType ~= SERVER_PRIVATE then
		ServerType = SERVER_OFFICIAL
	end
	MagicNumbersFromConfig = MagicNumber ~= nil or MagicNumber2 ~= nil or MagicNumber3 ~= nil
	if ServerType == SERVER_PRIVATE then
		-- rAthena/Hercules: accounts 2000000-100000000, npcs/mobs/summons from 110000000
		MagicNumber  = MagicNumber  or 110000000
		MagicNumber2 = MagicNumber2 or 2000000
		MagicNumber3 = MagicNumber3 or 100000000
	else
		MagicNumber  = MagicNumber  or 42000
		MagicNumber2 = MagicNumber2 or 100000
	end
	ApplyServerSkillOverrides()
end

-- Called for every actor in sight while ServerType is official (see AI()).
function DetectPrivateServer(id)
	if AutoDetectServerType ~= 1 or MagicNumbersFromConfig or id < 110000000 or IsMonster(id) ~= 1 then
		return
	end
	logappend("AAI_ERROR", "Monster ID "..id.." is from an rAthena/Hercules server: switching to ServerType = SERVER_PRIVATE. Set it in H_Config.lua to skip this check.")
	if TraceAIEnabled ~= 0 then TraceAI("Private server detected from monster ID "..id) end
	ServerType = SERVER_PRIVATE
	MagicNumber, MagicNumber2, MagicNumber3 = nil, nil, nil
	ApplyServerType()
end

-- Swaps per-server skill data (range, cooldown, targeting) defined in the SkillList files
function ApplyServerSkillOverrides()
	if ServerSkillOverrides==nil or ServerSkillOverrides[ServerType]==nil or SkillInfo==nil then
		return
	end
	for skill,o in pairs(ServerSkillOverrides[ServerType]) do
		if SkillInfo[skill]~=nil and o.info~=nil then
			for idx,value in pairs(o.info) do
				SkillInfo[skill][idx]=value
			end
		end
		if o.aoe~=nil and SkillAOEInfo~=nil then
			SkillAOEInfo[skill]=o.aoe
		end
		if o.spheres~=nil and SkillSphereCost~=nil then
			SkillSphereCost[skill]=o.spheres
		end
	end
end

-- Low actor IDs are summons/retainers on official servers only; private servers
-- share one ID range for monsters and summons, so they can't be told apart by ID.
function IsSummonID(id)
	if ServerType == SERVER_PRIVATE then
		return 0
	elseif id < MagicNumber then
		return 1
	end
	return 0
end

function	GetClass(m)
	if (IsSummonID(m)==1) then
		return 10
	elseif (IsActive[m]==0 and AutoDetectPlant==1) then
		return 11
	else
		return 0
	end
end

function IsRescueTarget(id)
	local tactrescue=GetTact(TACT_RESCUE,id)
	local target=GetActorTarget(id)
	local owner=OwnerID
	if target==owner then
		local hp = HPPercent(owner)
		if RescueOwnerLowHP > hp then
			if TraceAIEnabled ~= 0 then TraceAI("RescueOwnerLowHP -> rescue owner from "..id) end
			return 1
		elseif RescueOwnerLowHP < 0 and -1*RescueOwnerLowHP < hp then
			if TraceAIEnabled ~= 0 then TraceAI("RescueOwnerLowHP -> rescue of owner canceled "..id) end
			return 0
		end
	end
	if tactrescue==RESCUE_NEVER then
		return 0
	else	
		if TraceAIEnabled ~= 0 then TraceAI("tactrescue not never "..tactrescue.." id "..id) end
		if tactrescue==RESCUE_RETAINER then
			if MyFriends[target]==2 then
				return 1
			end
		elseif tactrescue==RESCUE_FRIEND then
			if MyFriends[target]==1 then
				return 1
			end
		elseif tactrescue==RESCUE_ALL then
			if IsFriendOrSelf(target)==1 and target ~=MyID then
				return 1
			end
		elseif tactrescue==RESCUE_OWNER then
			if target==OwnerID then
				return 1
			end
		elseif tactrescue==RESCUE_SELF then
			if target==MyID then
				return 1
			end
		end
	end
	return 0
end

-- Safe-map inference is deliberately local to this Lua instance: it is never saved in data/.
-- Map changes normally reload the AI; a confirmed marker remains useful after it leaves view.
local safeMapNPCSource = nil
local safeMapNPCMarkers = {}
local safeMapNPCDetected = false

function UpdateSafeMapDetection(actors)
	if SuppressSelfBuffsInSafeMaps ~= 1 or MyHomunType == nil then
		safeMapNPCDetected = false
		return
	end
	if SafeMapNPCs ~= safeMapNPCSource then
		safeMapNPCSource = SafeMapNPCs
		safeMapNPCMarkers = {}
		safeMapNPCDetected = false
		if type(SafeMapNPCs) == "string" then
			for token in SafeMapNPCs:gmatch("[^,%s]+") do
				local id, x, y = token:match("^(%d+)@(%d+):(%d+)$")
				if id == nil then id = token:match("^(%d+)$") end
				id, x, y = tonumber(id), tonumber(x), tonumber(y)
				if id and id > 0 and id <= 2147483647 and (x == nil or (x <= 2147483647 and y <= 2147483647)) then
					safeMapNPCMarkers[#safeMapNPCMarkers + 1] = { id, x, y }
				else
					logappend("AAI_ERROR", "Invalid SafeMapNPCs marker: "..token)
				end
			end
		end
	end
	if safeMapNPCDetected or #safeMapNPCMarkers == 0 then return end
	for _, actor in ipairs(actors) do
		if actor ~= MyID and actor ~= OwnerID and MyFriends[actor] ~= RETAINER and IsMonster(actor) == 0 then
			local x, y = GetPos(actor)
			if x ~= nil and y ~= nil and x >= 0 and y >= 0 then
				local class = GetActorClass(actor)
				for _, marker in ipairs(safeMapNPCMarkers) do
					if class == marker[1] and (marker[2] == nil or (x == marker[2] and y == marker[3])) then
						safeMapNPCDetected = true
						logappend("AAI_TARGETING", "Safe-map NPC marker matched: class="..class.." at "..x..","..y)
						return
					end
				end
			end
		end
	end
end

function IsAutoSelfBuffSuppressed(skill, target)
	return SuppressSelfBuffsInSafeMaps == 1 and safeMapNPCDetected and MyHomunType ~= nil
		and (target == MyID or GetSkillInfo(skill, 7) == 0)
end

function GetAutoBuffLevel(skill, level, target)
	if IsAutoSelfBuffSuppressed(skill, target) then return 0 end
	return GetCastableSkillLevel(skill, level)
end

function GetTargetClass(id)
-- 0 = no target, 1 = self 2= friend, -1 = other monster -2 = other player
	if id == MyID then
		return 1
	elseif id == 0 then
		return 0
	elseif (IsPlayer(id)==1) then
		if IsFriendOrSelf(id)==1 then
			return 2
		else
			return -2
		end
	elseif IsMonster(id)==1 then
		return -1
	else
		return 0
	end
end

--########################
--### Friend Functions ###
--########################


function IsFriend(id)
	if (id==OwnerID) then
		return 1
	elseif (id~= MyID) then
		local friendclass=MyFriends[id]
		if (friendclass==FRIEND or friendclass==RETAINER) then
			return 1
		end
	end
	return 0
end

function IsPVPFriend(id)
	if (id==OwnerID) then
		return 1
	elseif (id~= MyID) then
		local friendclass=MyFriends[id]
		if (friendclass==FRIEND or friendclass==RETAINER or friendclass==NEUTRAL or friendclass==ALLY) then
			return 1
		end
	end
	return 0
end

function IsFriendOrSelf(id)
	if (id==OwnerID or id == MyID) then
		return 1
	else
		if (MyFriends[id]~=nil) then
			return 1	
		end
	end
	return 0
end

function IsPlayer(id)
	if ServerType == SERVER_PRIVATE then
		if (id >= MagicNumber2 and id <= MagicNumber3) then
			return 1
		end
	elseif (id>MagicNumber2) then
		return 1
	end
	return 0
end

function UpdateFriends() 
	FriendsFile = io.open(ConfigPath.."A_Friends.lua", "w")
	if FriendsFile~=nil then
		FriendsFile:write (STRING_A_FRIENDS_HEAD)
		for k,v in pairs(MyFriends) do
			if (v==FRIEND or (v==PKFRIEND and PainkillerFriendsSave == 1)) then
				FriendsFile:write ("MyFriends["..k.."]="..v.." -- \n")
			end
		end
		FriendsFile:close()
	else
		if TraceAIEnabled ~= 0 then TraceAI("Failed to open A_Friends.lua for writing!") end
		logappend("AAI_ERROR","Failed to open A_Friends.lua for writing!")
	end
end

--########################
--### Monster functions###
--########################


function GetAggroCount(target)
	local aggrocount=0
	if target ==nil then
		for k,v in pairs(Targets) do
			if v[2] > 0 then -- it's aggressive
				local distance = GetDistanceA(OwnerID,k)
				if (distance <= GetMoveBounds()) then
					aggrocount=aggrocount+1*GetTact(TACT_WEIGHT,k)
				end
			end
		end
	else
		for k,v in pairs(Targets) do
			if GetV(V_TARGET,k)==target then
				aggrocount=aggrocount+1*GetTact(TACT_WEIGHT,k)
			end
		end
	end
	return aggrocount
end

function GetMobCount(skill,level,target,aggro)
	local mobcount=0
	if skill==0 or level==0 then 
		return 0
	end
	local skillaoe=GetSkillAoESize(skill,level)
	local x,y=GetPos(MyID)
	if skillaoe==nil then
		-- Legacy shapes for these two mercenary skills. They only run when SkillAOEInfo has no
		-- entry for the skill; the shipped M_SkillList.lua defines both, so today the generic
		-- branch below is what actually counts them (FAS as a 1x1 area).
		if skill == ML_BRANDISH then
			for k,v in pairs (Targets) do
				if GetV(V_MOTION,k)~=MOTION_DEAD then
					if (GetDistanceA(MyID,k)<=1 and GetDistanceA(target,k) <=1 and (v[2]>0 or aggro~=0)) then
						mobcount=mobcount+1*GetTact(TACT_WEIGHT,k)
					elseif (GetDistanceA(MyID,k) ==2 and GetDistance3(MyID,k) < 2.5 and GetDistance3(target,k) < 2.5 and (v[2]>0 or aggro~=0)) then -- sides, 2 cells to either side of target/merc
						mobcount=mobcount+1*GetTact(TACT_WEIGHT,k)
					end
				end
			end
		elseif skill== MA_SHARPSHOOTING then
			local mx,my=GetV(V_POSITION,target)
			local dx=math.abs(x-mx)
			local dy=math.abs(y-my)
			if ((dx==0) or (dx==1 and dy>1) or (dx==2 and dy>6) or (dx==3 and dy>9) or (dx==4 and dy>11)) then 
				if my>y then
					mobcount=GetFASTargetCount(MyID,0,1,aggro)
				elseif my<y then
					mobcount=GetFASTargetCount(MyID,0,-1,aggro)
				end
			elseif ((dy==0) or (dy==1 and dx>1) or (dy==2 and dx>6) or (dy==3 and dx>9) or (dy==4 and dx>11)) then
				if mx>x then
					mobcount=GetFASTargetCount(MyID,1,0,aggro)
				elseif mx<x then
					mobcount=GetFASTargetCount(MyID,-1,0,aggro)
				end
			-- diagonals (directions match GetFASDirection: east+south = 1,-1, west+north = -1,1)
			elseif mx>x then
				if my>y then
					mobcount=GetFASTargetCount(MyID,1,1,aggro)
				else
					mobcount=GetFASTargetCount(MyID,1,-1,aggro)
				end
			elseif my>y then
				mobcount=GetFASTargetCount(MyID,-1,1,aggro)
			else
				mobcount=GetFASTargetCount(MyID,-1,-1,aggro)
			end
		end
	else -- we have a wellbehaved skill
		if IsCasterCenteredAoE(skill) then
			target=MyID
		end
		local range=(skillaoe-1)/2
		local logging = LogEnable and LogEnable["AAI_MOBCOUNT"] == 1
		local logstring=""
		-- the center's position is read once, not once per monster
		local tx,ty=GetPos(target)
		for k,v in pairs(Targets) do
			local tbas=GetTact(TACT_BASIC,k)
			local dist = GetDistanceAPR(k,tx,ty)
			if logging then
				logstring=logstring.."|"..k.."v[2]"..v[2].."t"..GetV(V_TARGET,k).."m"..GetV(V_MOTION,k).."aggro"..aggro
			end
			if dist <= range and (v[2]>0 or aggro~=0) and tbas~=0 then
				local w = AoEMobWeight(skill,k)
				mobcount=mobcount+w
				if logging then
					logstring=logstring.."add:"..w.."new:"..mobcount
				end
			end			
		end
		if logging then
			logappend("AAI_MOBCOUNT","Mobcount on well-behaved skill "..FormatSkill(skill,level).." range "..range.." logstring: "..logstring.." result: "..mobcount)
		end
	end
	return mobcount
end

-- Monster to aim a target-centered AoE at: the one whose area holds the most AoEMobWeight
-- (same count as GetMobCount(skill,level,k,1)). Positions and weights are read once instead of
-- once per candidate, so a screen of n monsters costs n GetV calls rather than n^2.
function GetBestAoETarget(myid,skill,level)
	local size=GetSkillAoESize(skill,level)
	if size==nil or IsCasterCenteredAoE(skill) then
		local mcount=0
		local result=-1
		for k,v in pairs(Targets) do
			if GetTact(TACT_BASIC,k)~=0 and IsInAttackSight(myid,k,skill,level)==true then
				local count=GetMobCount(skill,level,k,1)
				if mcount < count then
					result=k
					mcount=count
				end
			end
		end
		return result
	end
	local range=(size-1)/2
	local mobs={}
	local pos={}
	for k,v in pairs(Targets) do
		if GetTact(TACT_BASIC,k)~=0 then
			local x,y=GetPos(k)
			pos[k]={x,y}
			mobs[#mobs+1]={k,x,y,AoEMobWeight(skill,k)}
		end
	end
	local mcount=0
	local result=-1
	for k,v in pairs(Targets) do
		if pos[k]~=nil and IsInAttackSight(myid,k,skill,level)==true then
			local tx,ty=pos[k][1],pos[k][2]
			local count=0
			if tx ~= -1 then
				for i=1,#mobs do
					local m=mobs[i]
					if m[2] ~= -1 and math.abs(m[2]-tx) <= range and math.abs(m[3]-ty) <= range then
						count=count+m[4]
					end
				end
			end
			if mcount < count then
				result=k
				mcount=count
			end
		end
	end
	return result
end

-- Context for TargetPriority: the damage skills with a known element, and the first target-centered
-- AoE skill the AI could cast (used to count clusters).
function TargetPriorityContext()
	local ctx = {skills = {}, aoe = nil}
	for _, v in ipairs(GetTargetedSkills(MyID)) do
		local skill, level = v[2], v[3]
		if skill ~= 0 then
			if SkillElement and SkillElement[skill] ~= nil then
				ctx.skills[#ctx.skills + 1] = skill
			end
			if ctx.aoe == nil and AutoMobMode ~= 0 and IsMobSkillType(v[1]) and GetSkillAoESize(skill, level) ~= nil
				and not IsCasterCenteredAoE(skill) then
				ctx.aoe = {skill, level}
			end
		end
	end
	return ctx
end

-- True when none of the AI's elemental skills would hurt the target enough (plain attacks still do)
function TargetImmuneToSkills(ctx, id)
	if UseMobInfo == 0 or #ctx.skills == 0 then
		return false
	end
	for _, skill in ipairs(ctx.skills) do
		if SkillElementOK(skill, id) then
			return false
		end
	end
	return true
end

-- id -> whole number of AoEMobWeight inside the AoE skill ctx.aoe if it were cast on id
function AoEClusterWeights(aoe, ids)
	local skill, level = aoe[1], aoe[2]
	local range = (GetSkillAoESize(skill, level) - 1) / 2
	local mobs = {}
	for k in pairs(Targets) do
		if GetTact(TACT_BASIC, k) ~= 0 then
			local x, y = GetPos(k)
			mobs[#mobs + 1] = {x, y, AoEMobWeight(skill, k)}
		end
	end
	local result = {}
	for _, id in ipairs(ids) do
		local tx, ty = GetPos(id)
		local count = 0
		if tx ~= -1 then
			for i = 1, #mobs do
				local m = mobs[i]
				if m[1] ~= -1 and math.abs(m[1] - tx) <= range and math.abs(m[2] - ty) <= range then
					count = count + m[3]
				end
			end
		end
		result[id] = math.floor(count + 1e-6)
	end
	return result
end

-- SelectEnemy can run two or three times per AI() call (owner/friend targets, the normal enemy
-- list, the tank list) and used to rebuild the same priority context and cluster weights every
-- time. Both only depend on the skills and on Targets, so they are cached for the rest of the
-- tick; AI() resets them with the other per-tick caches.
TargetPriorityCtx = nil
TargetClusterWeightsCache = nil

function GetTargetPriorityContext()
	if TargetPriorityCtx == nil then
		TargetPriorityCtx = TargetPriorityContext()
	end
	return TargetPriorityCtx
end

function GetTargetClusterWeights()
	if TargetClusterWeightsCache == nil then
		local ids = {}
		for k in pairs(Targets) do ids[#ids + 1] = k end
		TargetClusterWeightsCache = (TargetPriorityCtx and TargetPriorityCtx.aoe)
			and AoEClusterWeights(TargetPriorityCtx.aoe, ids) or {}
	end
	return TargetClusterWeightsCache
end

-- Best cell to center a ground AoE on, within range of myid. Each monster within 20 cells of the
-- owner adds its AoEMobWeight; ties keep the first cell found (lowest x, then lowest y).
-- Only cells covered by some monster's area can beat 0, so just those are scored, each with a
-- 2D prefix sum lookup: O(monsters * area) instead of O(range^2 * area^2) per call.
function GetBestAoECoord(myid,skill,level)
	local range=GetSkillInfo(skill,2,level)
	local aoesize=((GetSkillAoESize(skill,level) or 1)-1)/2
	local myx,myy=GetPos(myid)
	local ox,oy=GetPos(OwnerID)
	-- weights summed per cell, and the bounding box of the occupied cells
	local cells, minx, maxx, miny, maxy = {}, nil, nil, nil, nil
	for k,v in pairs(Targets) do
		if GetTact(TACT_BASIC,k)~=0 then
			local x,y=GetPos(k)
			if x < ox+20 and x > ox-20 and y < oy+20 and y > oy-20 then
				local w = AoEMobWeight(skill,k)
				if w ~= 0 then
					local col = cells[x]
					if col == nil then col = {}; cells[x] = col end
					col[y] = (col[y] or 0) + w
					if minx == nil or x < minx then minx = x end
					if maxx == nil or x > maxx then maxx = x end
					if miny == nil or y < miny then miny = y end
					if maxy == nil or y > maxy then maxy = y end
				end
			end
		end
	end
	if minx == nil then
		return -1,-1
	end
	-- prefix sums over the box: P[x][y] = weight in [minx..x] x [miny..y]
	local P = {}
	local zero = {}
	for x=minx-1,maxx do P[x] = {} end
	for y=miny-1,maxy do P[minx-1][y] = 0 end
	for x=minx,maxx do
		local px, ppx, col = P[x], P[x-1], cells[x] or zero
		px[miny-1] = 0
		for y=miny,maxy do
			px[y] = (col[y] or 0) + px[y-1] + ppx[y] - ppx[y-1]
		end
	end
	local function boxsum(x1,y1,x2,y2)
		if x1 < minx then x1 = minx end
		if y1 < miny then y1 = miny end
		if x2 > maxx then x2 = maxx end
		if y2 > maxy then y2 = maxy end
		if x1 > x2 or y1 > y2 then return 0 end
		return P[x2][y2] - P[x1-1][y2] - P[x2][y1-1] + P[x1-1][y1-1]
	end
	-- candidate centers: in range of myid and within aoesize of some monster
	local cx1, cx2 = math.max(myx-range, minx-aoesize), math.min(myx+range, maxx+aoesize)
	local cy1, cy2 = math.max(myy-range, miny-aoesize), math.min(myy+range, maxy+aoesize)
	local mcount, resultx, resulty = 0, -1, -1
	for xx=cx1,cx2 do
		for yy=cy1,cy2 do
			local thiscount = boxsum(xx-aoesize,yy-aoesize,xx+aoesize,yy+aoesize)
			-- weights like 0.9 or 1.75 leave rounding noise in the sums: a cell must win by more than that
			if thiscount > mcount + 1e-6 then
				mcount = thiscount
				resultx,resulty = xx,yy
			end
		end
	end
	return resultx,resulty
end

function GetBestBrandishTarget(myid)
	local mobs =0
	local maxmobs = 0
	local besttarget= -1
	for k,v in pairs(Targets) do
		if (GetDistanceA(myid,k) <=1) then --Is a target in range to brandish
			mobs = 0
			for kk,vv in pairs (Targets) do
				local tbas=GetTact(TACT_BASIC,kk)
				if tbas ~= 0 then
					if (GetDistanceA(myid,kk)<=1 and GetDistanceA(k,kk) <=1) then
						mobs=mobs+1
					elseif (GetDistanceA(myid,kk) ==2 and GetDistance3(myid,kk) < 2.5 and GetDistance3(k,kk) < 2.5)then -- sides, 2 cells to either side of target/merc
						mobs=mobs+1
					end
				end
			end
			if (mobs > maxmobs) then
				maxmobs = mobs
				besttarget = k
			end
		end
	end
	return besttarget
end

function GetBestFASTarget(myid)
	local options = GetFASOptions(myid)
	local mincount=0
	local target=-1
	for x,v in pairs(options) do
		for y,v2 in pairs(v) do
			--TraceAI("GetBestFAST "..x.." "..y.." "..v2)
			if v2~=0 then
				local count=GetFASTargetCount(myid,x,y)
				if count > mincount then
					mincount = count
					target = v2
				end
			end
		end
	end
	return target,mincount			
end

function GetFASDirection(myid,target)
	local x,y=GetV(V_POSITION,myid)
	if GetDistanceA(myid,target) < 15 then
		local mx,my=GetV(V_POSITION,target)
		local dx=math.abs(x-mx)
		local dy=math.abs(y-my)
		if ((dx==0) or (dx==1 and dy>1) or (dx==2 and dy>6) or (dx==3 and dy>9) or (dx==4 and dy>11)) then 
			if my>=y then
				return 0,1 --n
			elseif my<y then
				return 0,-1 --s
			end
		elseif ((dy==0) or (dy==1 and dx>1) or (dy==2 and dx>6) or (dy==3 and dx>9) or (dy==4 and dx>11)) then
			if mx>x then
				return 1,0 --e
			elseif mx<x then
				return-1,0 --w
			end
		-- diagonals
		elseif mx>x then
			if my>=y then
				return 1,1 --ne
			else
				return 1,-1 --se
			end
		elseif my>=y then
			return -1,1 --nw
		else
			return -1,-1 --sw
		end
	end
end

function GetFASOptions(myid)
	local x,y=GetV(V_POSITION,myid)
	local noption,eoption,soption,woption=0,0,0,0
	local neoption,nwoption,seoption,swoption=0,0,0,0
	for k,v in pairs(Monsters) do
		if TraceAIEnabled ~= 0 then TraceAI("FAS loop id: "..k) end
		if GetDistanceA(myid,k) < 15 then
			local mx,my=GetV(V_POSITION,k)
			local dx=math.abs(x-mx)
			local dy=math.abs(y-my)
			if ((dx==0) or (dx==1 and dy>1) or (dx==2 and dy>6) or (dx==3 and dy>9) or (dx==4 and dy>11)) then 
				if my>y then
					noption=k
				elseif my<y then
					soption=k
				end
			elseif ((dy==0) or (dy==1 and dx>1) or (dy==2 and dx>6) or (dy==3 and dx>9) or (dy==4 and dx>11)) then
				if mx>x then
					eoption=k
				elseif mx<x then
					woption=k
				end
			-- diagonals
			elseif mx>x then
				if my>=y then
					neoption=k
				else
					seoption=k
				end
			elseif my>=y then
				nwoption=k
			else
				swoption=k
			end
		end
		if (noption~=0 and soption~=0 and eoption~=0 and woption~=0 and neoption~=0 and seoption~=0 and swoption~=0 and nwoption~=0) then
			if TraceAIEnabled ~= 0 then TraceAI("All Options Avail - break") end
			break
		end
	end
	local result={[-1]={[-1]=swoption,[0]=woption,[1]=nwoption},[0]={[-1]=soption,[0]=0,[1]=noption},[1]={[-1]=seoption,[0]=eoption,[1]=neoption}}
	if TraceAIEnabled ~= 0 then TraceAI("Returning FAS Options: "..swoption.."-"..woption.."-"..nwoption.." "..soption.."--"..noption.." "..seoption.."-"..eoption.."-"..neoption) end
	return result
end

function GetFASTargetCount(myid,directionx,directiony,aggro)
	local x,y=GetV(V_POSITION,myid)
	local s=directionx+directiony
	if TraceAIEnabled ~= 0 then TraceAI("GFASTC: "..s) end
	local count=0
	local xmin,xmax,ymin,ymax,miny,maxy
	if s==1 or s==-1 then -- straight
		if directiony==0 then --Horizontal
			ymin=y-1
			ymax=y+1
			if directionx==1 then --East
				xmin=x
				xmax=x+14
			else
				xmin=x-14
				xmax=x
			end
		else	--Vertical
			xmin=x-1
			xmax=x+1
			if directiony==1 then -- north
				ymin=y
				ymax=y+14
			else
				ymin=y-14
				ymax=y
			end
		end
		for k,v in pairs(Targets) do
			local mx,my=GetV(V_POSITION,k)
			--logappend("AAI_mobcount","straight monster:"..xmin.."-"..xmax..","..ymin.."-"..ymax.." "..mx..","..my)
			if GetTact(TACT_BASIC,k)~=0 and mx>=xmin and xmax>=mx and my>=ymin and ymax>=my then
				count=count+1
			end
		end
		--logappend("AAI_mobcount","straight:"..xmin.."-"..xmax..","..ymin.."-"..ymax.." count"..count)
		return count
	else	--Diagonal
		for k,v in pairs(Targets) do
			if GetTact(TACT_BASIC,k)~=0 and IsNotKS(MyID,k)==1 then
				local mx,my=GetV(V_POSITION,k)
				if directionx==1 then --east
					if (mx+1>=x and x+14>=mx) then -- has prayer of hitting
						if mx==x-1 then
							if my==y+directiony then
								count=count+1
							end
						elseif mx==x then
							if (my==y or my==y+directiony or my==y+2*directiony) then
								count=count+1
							end
						elseif mx==x+14 then
							if my==y+12*directiony then
								count=count+1
							end
						elseif mx==x+13 then
							if (my==y+11*directiony or my==y+10*directiony or my==y+12*directiony) then
								count=count+1
							end
						else	--not a special case
							if directiony==1 then
								miny=y-2+(mx-x)
								maxy=miny+5
							else
								maxy=y+2-(mx-x)
								miny=maxy-5
							end
							if my>=miny and maxy>=my then
								count=count+1
							end
						end
					end
				else --west
					if mx-1<=x and x-14<=mx then -- has prayer of hitting
						if mx==x+1 then
							if my==y+directiony then
								count=count+1
							end
						elseif mx==x then
							if (my==y or my==y+directiony or my==y+2*directiony) then
								count=count+1
							end
						elseif mx==x-14 then
							if my==y+12*directiony then
								count=count+1
							end
						elseif mx==x-13 then
							if (my==y+11*directiony or my==y+10*directiony or my==y+12*directiony) then
								count=count+1
							end
						else	--not a special case
							if directiony==1 then
								miny=y-2+(x-mx)
								maxy=miny+5
							else
								maxy=y+2-(x-mx)
								miny=maxy-5
							end
							if my>=miny and maxy>=my then
								count=count+1
							end
						end
					end
				end
			end
		end
		--logappend("AAI_mobcount","diagonal:"..count)
	end
	return count
end

function IsHiddenOnScreen(myid) --Currently disabled - assume there is never hidden on screen.
	return 1
end

function IsHomun(myid)
	-- AI.lua and AI_M.lua run in separate Lua states, so our own answer never changes
	if myid==MyID and myid~=nil then
		if IsHomunSelf==nil then
			IsHomunSelf = (GetV(V_HOMUNTYPE,myid)~=nil) and 1 or 0
		end
		return IsHomunSelf
	end
	if (GetV(V_HOMUNTYPE,myid)~=nil) then
		return 1
	end
	return 0

end

function GetMerType(myid)
	local merctype=GetV(V_MERTYPE,myid)
	local classid=GetV(V_TYPE,myid)
	if TraceAIEnabled ~= 0 then TraceAI("Merc is homun?"..IsHomun(myid)) end
	if (merctype~=1 and merctype~=nil) then
		if type(merctype) == "number" and merctype > 30 then
			logappend("AAI_ERROR","Invalid merctype reported"..merctype)
		end
		return merctype
	else
		local classProfile=MercenaryClassMap[classid]
		if classProfile~=nil then
			return classProfile
		end
		local mhp=GetV(V_MAXHP,myid)
		local msp=GetV(V_MAXSP,myid)
		if (mhp ~= nil and msp ~= nil and mhp > 250 and mhp < 333 and msp >= 200 and 250 >= msp ) then -- it's an archer 1
			return ARCHER01
		elseif (mhp == 7513 and msp == 201) then
			if TraceAIEnabled ~= 0 then TraceAI("Newly summoned Pengineer") end
			return PENGINEER
		elseif (mhp ~= nil and msp ~= nil and mhp >= 4000 and 5000 >= mhp and msp >= 50 and msp < 65 ) then -- looks like a kitty!
			if TraceAIEnabled ~= 0 then TraceAI("Wild Rose") end
			return WILDROSE
		elseif (mhp ~= nil and msp ~= nil and mhp >= 7513 and 8500 >= mhp and msp >= 201 and msp < 250 ) then
			if TraceAIEnabled ~= 0 then TraceAI("Pengineer") end
			return PENGINEER
		elseif (mhp ~= nil and msp ~= nil and mhp >= 7200 and 7512 >= mhp and msp >= 200 and msp < 250 ) then -- looks like a dopple!
			if TraceAIEnabled ~= 0 then TraceAI("Dopple Merc") end
			return DOPPLEMERC
		elseif (mhp ~= nil and msp ~= nil and mhp >= 10000 and 13000 >= mhp and msp >= 220 and msp < 300 ) then -- looks like alice!
			if TraceAIEnabled ~= 0 then TraceAI("Alice") end
			return ALICE
		elseif	(mhp ~= nil and msp ~= nil and mhp >= 6100 and 7200 >= mhp and msp >= 180 and msp < 250 ) then -- looks like a mimic!
			if TraceAIEnabled ~= 0 then TraceAI("Mimic") end
			return MIMIC
		elseif (mhp ~= nil and msp ~= nil and mhp >= 7500 and 9500 >= mhp and msp >= 180 and msp < 220 ) then -- looks like a disguise!
			if TraceAIEnabled ~= 0 then TraceAI("Disguise") end
			return DISGUISE
		elseif (mhp ~= nil and msp ~= nil and mhp >= 7000 and 8500 >= mhp and msp >= 250 and msp < 320 ) then -- looks like a male GM mercenary!
			if TraceAIEnabled ~= 0 then TraceAI("GM Mercenary") end
			return GMMALE
		elseif (mhp ~= nil and msp ~= nil and mhp > 12300 and 14500 >= mhp and msp >= 450 and msp < 600 ) then -- Nice stats, must be one of them overpowerd isis mercs
			if TraceAIEnabled ~= 0 then TraceAI("ISIS Mercenary") end
			return ISIS
		else
			if TraceAIEnabled ~= 0 then TraceAI("Unknown merc type. Contact the developer ASAP.") end
			return UNKNOWNMER
		end
	end
end

function GetMercenaryStartupDiagnostics(myid)
	local merctype = MercType or UNKNOWNMER
	local skills, skillids, candidateids = {}, {}, {}
	for skill in pairs(SkillList[merctype] or {}) do
		skillids[#skillids+1] = skill
	end
	table.sort(skillids)
	for _,skill in ipairs(skillids) do
		local info = SkillInfo[skill]
		local name = info and info[1] or tostring(skill)
		local level = SkillList[merctype][skill]
		local range = GetV(V_SKILLATTACKRANGE,myid,skill)
		skills[#skills+1] = name.." Lv"..level.." range "..tostring(range)
	end
	for profile, profileSkills in pairs(SkillList) do
		if type(profile) == "number" and ((profile >= 1 and profile <= 30) or (profile >= UNKNOWNMER and profile <= MERC_PROFILE_MAX)) then
			for skill in pairs(profileSkills) do
				candidateids[skill] = true
			end
		end
	end
	local observed = {}
	for skill in pairs(candidateids) do
		local range = GetV(V_SKILLATTACKRANGE,myid,skill)
		if range ~= nil and range > 1 then
			local info = SkillInfo[skill]
			observed[#observed+1] = (info and info[1] or tostring(skill)).." range "..tostring(range)
		end
	end
	table.sort(observed)
	return "Mercenary profile: class="..tostring(GetV(V_TYPE,myid))
		.." reportedType="..tostring(GetV(V_MERTYPE,myid))
		.." detectedType="..tostring(merctype)
		.." maxHP="..tostring(GetV(V_MAXHP,myid))
		.." maxSP="..tostring(GetV(V_MAXSP,myid))
		.." profileSkills=["..table.concat(skills,", ").."]"
		.." observedSkillRanges=["..table.concat(observed,", ").."]"
end

function IsNotKS(myid,target)
	--TraceAI("Checking for KS:"..target)
	local targettarget=GetV(V_TARGET,target)
	local motion=GetV(V_MOTION,target)
	local tactks=GetTact(TACT_KS,target)
	if (target==MyEnemy and BypassKSProtect==1) then --If owner has told homun to attack explicity, let it.
		return 1
	end
	if target==nil then
		if TraceAIEnabled ~= 0 then TraceAI("IsNotKS") end
	end
	if (IsPlayer(target)==1) then
		--TraceAI("PVP - not KS")
		return 1
	elseif (IsFriend(targettarget)==1 or targettarget==myid) then
		--TraceAI("Not KS - "..target.." fighting friend: "..targettarget)
		return 1
	elseif ((tactks==KS_POLITE or DoNotAttackMoving ==1) and motion==MOTION_MOVE) then
		return 0
	elseif (tactks==KS_ALWAYS) then
		--TraceAI("It's an FFA monster, not a KS")
		return 1
	elseif targettarget > 0 and IsMonster(targettarget)~=1 and Actors[targettarget]==1 then
		--TraceAI("Is KS - "..target.." attacking player "..targettarget.." motion "..motion)
		return 0
	else
		--TraceAI("Not Targeted - seeing if anyone is targeting it")
		local actors = GetActors()
		for i,v in ipairs(actors) do
			if (IsMonster(v)~=1 and IsFriendOrSelf(v)==0) then
				if (GetV(V_TARGET,v) == target and (v > 100000 or KSMercHomun ~=1)) then
					--TraceAI("Is KS - "..target.." is targeted by "..v)
					return 0
				end
			end
		end
	--TraceAI("Not KS - "..target.." is not targeted by any other player.")
	return 1
	end
end
function GetKSReason(myid,target)
	--TraceAI("Checking for KS:"..target)
	local targettarget=GetV(V_TARGET,target)
	local motion=GetV(V_MOTION,target)
	local tactks=GetTact(TACT_KS,target)
	if (target==MyEnemy and BypassKSProtect==1) then --If owner has told homun to attack explicity, let it.
		return "KS Protect bypassed"
	end
	if target==nil then
		if TraceAIEnabled ~= 0 then TraceAI("IsNotKS") end
	end
	if (IsPlayer(target)==1) then
		--TraceAI("PVP - not KS")
		return "PVP, not KS"
	elseif ((tactks==KS_POLITE or DoNotAttackMoving ==1) and motion==MOTION_MOVE) then
		return "KS polite aka DoNotAttackMoving"
	elseif (IsFriend(targettarget)==1 or targettarget==myid) then
		--TraceAI("Not KS - "..target.." fighting friend: "..targettarget)
		return "Not KS - enemy attacking "..targettarget
	elseif (tactks==KS_ALWAYS) then
		--TraceAI("It's an FFA monster, not a KS")
		return "FFA monster"
	elseif targettarget > 0 and IsMonster(targettarget)~=1 and Actors[targettarget]==1 then
		--TraceAI("Is KS - "..target.." attacking player "..targettarget.." motion "..motion)
		if MyFriends[targettarget]~=nil then
			return "KS - enemy is attacking "..targettarget.." MyFriends: "..MyFriends[targettarget]
		else
			return "KS - enemy is attacking "..targettarget
		end
	else
		--TraceAI("Not Targeted - seeing if anyone is targeting it")
		local actors = GetActors()
		for i,v in ipairs(actors) do
			if (IsMonster(v)~=1 and IsFriendOrSelf(v)==0) then
				if (GetV(V_TARGET,v) == target and (v > 100000 or KSMercHomun ~=1)) then
					--TraceAI("Is KS - "..target.." is targeted by "..v)
					if MyFriends[v]~=nil then
						return "KS - enemy attacked by "..v.." MyFriends: "..MyFriends[v]
					else
						return "KS - enemy attacked by "..v
					end
				end
			end
		end
	--TraceAI("Not KS - "..target.." is not targeted by any other player.")
	return "not KS, not targeted by anything"
	end
end
--########################
--### HP/SP % functions###
--########################

-- HP can't change within one AI() call; AI() empties ActorHPCache at the start of every tick.
ActorHPCache = {}
function HPPercent(id)
	if id ~= nil then
		local cached = ActorHPCache[id]
		if cached ~= nil then
			return cached
		end
	end
	local maxHP=GetV(V_MAXHP,id)
	local curHP=GetV(V_HP,id)
	local percHP=100*curHP/maxHP
	if id ~= nil then
		ActorHPCache[id] = percHP
	end
	return percHP
end

-- Damage-aware defence: the AI cannot see incoming hits, only its own HP. Each tick records
-- the HP drop since the previous tick (heals are ignored) and sums them over a 3 s window.
DamageSamples = {}
DamageLastHP = nil
DAMAGE_WINDOW = 3000
function DamageSample(myid)
	local hp = GetV(V_HP,myid)
	local now = GetTick()
	if DamageLastHP ~= nil and hp < DamageLastHP then
		DamageSamples[#DamageSamples+1] = {now, DamageLastHP-hp}
	end
	DamageLastHP = hp
	while DamageSamples[1] ~= nil and now - DamageSamples[1][1] > DAMAGE_WINDOW do
		table.remove(DamageSamples,1)
	end
end

function InDanger(myid)
	if (UseDamageDanger or 0) ~= 1 then return 0 end
	local maxhp = GetV(V_MAXHP,myid)
	if maxhp <= 0 or HPPercent(myid) >= (DamageDangerHP or 60) then return 0 end
	local lost = 0
	for i,v in ipairs(DamageSamples) do lost = lost + v[2] end
	if 100*lost/maxhp >= (DamageDangerDrop or 30) then return 1 end
	return 0
end

function SPPercent(id)
	local maxSP=GetV(V_MAXSP,id)
	local curSP=GetV(V_SP,id)
	local percSP=100*curSP/maxSP
	return percSP
end

--########################
--### Spacial functions###
--########################
OldMove=Move

function Move(myid,x,y)
	local ox,oy = GetV(V_POSITION,myid)
	local dis = GetDistance(ox,oy,x,y)
	local dis2owner=GetDistanceAPR(OwnerID,x,y)
	local newx,newy=x,y
	-- hard limit: never walk more than 14 cells from the owner. A mindlessly explicit order to
	-- fight a monster (CommandedFightStay) is the exception: the owner may be weak and want the
	-- homunculus to fight away from him.
	local commanded = (CommandedFightStay == 1 and MyEnemy ~= 0 and MyEnemy == CommandedEnemy)
	if dis2owner > 14 and not commanded then 
		logappend("AAI_ERROR","Attempt to move to location "..x..","..y.." which is "..dis2owner.." cells from owner, call disregarded")
		return 
	elseif dis > 15  then
		--factor = 14/dis
		local factor=0.5+((math.random(3)-2)*0.1)
		if dis > 25 then 
			factor =0.4+((math.random(3)-2)*0.1)
		end
		local dx,dy = x-ox,y-oy
		if math.random(2)==1 then
			dx=math.ceil(factor*dx)
		else 
			dx=math.floor(factor*dx)
		end
		if math.random(2)==1 then
			dy=math.ceil(factor*dy)
		else 
			dy=math.floor(factor*dy)
		end
		if _VERSION=="Lua 5.1" then 
			while TakenCells[CellKey(x+dx, y+dy)] do
				factor=factor-0.08
				if math.random(2)==1 then
					dx=math.ceil(factor*(x-ox))
				else 
					dx=math.floor(factor*(x-ox))
				end
				if math.random(2)==1 then
					dy=math.ceil(factor*(y-oy))
				else 
					dy=math.floor(factor*(y-oy))
				end
			end
		end
		if x==MyDestX and y==MyDestY then
			newx=ox+dx
			newy=oy+dy
			MyDestX,MyDestY=newx,newy
			if TraceAIEnabled ~= 0 then TraceAI("MOVE: Attempt to move more than 15 cells, destination + MyDest adjusted: "..x..","..y.." "..dis.." "..factor.."new: "..newx..","..newy) end
		else
			newx=ox+dx
			newy=oy+dy
			if TraceAIEnabled ~= 0 then TraceAI("MOVE: Attempt to move more than 15 cells, destination adjusted: "..x..","..y.." "..dis.." "..factor.."new: "..newx..","..newy) end
		end
	end
	if (LagReduction and LagReduction ~=0) then
		modtwROMoveX,modtwROMoveY=x,y
		return
	else 
		return OldMove(myid,newx,newy)
	end
end


OldSkillObject=SkillObject
function SkillObject(myid,lvl,skill,target)
	if skill==8041 or skill==8043 or skill==8020 or skill==8025 then
		logappend("AAI_ERROR","Attempted to use skill "..SkillInfo[skill][1].." improperly. Check for corrupt H_SkillInfo or badly behaved addon")
	else
		if (LagReduction and LagReduction ~=0) then
			modtwROSkillObjectID=skill
			modtwROSkillObjectLV=lvl
			modtwROSkillObjectTarg=target
		else
			return OldSkillObject(myid,lvl,skill,target)
		end
	end
end

OldAttack=Attack
function Attack(myid,target)
	if SuperPassive==1 then
		if TraceAIEnabled ~= 0 then TraceAI("Notice: Attack() called while in SuperPassive. MyEnemy "..MyEnemy.." MyState "..MyState) end
	end
	if (LagReduction and LagReduction ~=0) then
		modtwROAttackTarget=target
	else
		return OldAttack(myid,target)
	end
end

OldSkillGround=SkillGround
function SkillGround(myid,lvl,skill,x,y)
	if (LagReduction and LagReduction ~=0) then
		modtwROSkillGroundX=x
		modtwROSkillGroundY=y
		modtwROSkillGroundID=skill
		modtwROSkillGroundLV=lvl
	else
		return OldSkillGround(myid,lvl,skill,x,y)
	end
end

function	GetDistance (x1,y1,x2,y2)
	return math.floor(math.sqrt((x1-x2)^2+(y1-y2)^2))
end

function	GetDistance2 (id1, id2)
	local x1, y1 = GetPos (id1)
	local x2, y2 = GetPos (id2)
	if (x1 == -1 or x2 == -1) then
		return -1
	end
	return GetDistance (x1,y1,x2,y2)
end


function GetDistanceRect(id1,id2)
	local x1, y1 = GetPos (id1)
	local x2, y2 = GetPos (id2)
	if (x1 == -1 or x2 == -1) then
		return 999
	end
	local x=x1-x2
	local y=y1-y2
	return math.max(math.abs(x),math.abs(y))
end

function GetDistance3(id1,id2) 
	local x1, y1 = GetPos (id1)
	local x2, y2 = GetPos (id2)
	if (x1 == -1 or x2 == -1) then
		return -1
	end
	return math.sqrt((x1-x2)^2+(y1-y2)^2)
end

function GetAggroDist()
	if OwnerPosX[10]==OwnerPosX[1] and OwnerPosY[10]==OwnerPosY[1] then
		return StationaryAggroDist
	else
		return MobileAggroDist
	end
end

function GetMoveBounds()
	if OwnerPosX[10]==OwnerPosX[1] and OwnerPosY[10]==OwnerPosY[1] then
		return StationaryMoveBounds
	else
		return MobileMoveBounds
	end
end

-- Stay-away: while idle, keep about StayAwayDistance cells (square distance) from the owner,
-- never more than the move bounds allow. StayAwayHold = 1 parks at one spot and returns to it
-- after fights instead of following the owner's every step.
StayAwayParkX, StayAwayParkY = 0, 0
StayAwayTries = 0
StayAwayRetryTick = 0
StayAwayAngles = { 0, 45, -45, 90, -90, 135, -135, 180 }

function GetStayAwayDistance()
	local n = StayAwayDistance
	if n == nil or n <= 0 or IsHomun(MyID) ~= 1 then
		return 0
	end
	return math.max(2, math.min(n, GetMoveBounds() - 2))
end

-- true: moving to the keep-away spot, false: in place, nil: not applicable (normal following)
function DoStayAway()
	local n = GetStayAwayDistance()
	if n == 0 or ReturnToMoveHold ~= 0 or GetTick() < StayAwayRetryTick then
		StayAwayParkX, StayAwayParkY = 0, 0
		return nil
	end
	local od = GetDistanceAR(MyID, OwnerID)
	if od >= 999 or od > GetMoveBounds() then
		StayAwayParkX, StayAwayParkY = 0, 0
		return nil
	end
	local mx, my = GetV(V_POSITION, MyID)
	local destx, desty
	if StayAwayHold == 1 and StayAwayParkX ~= 0 then
		local pd = GetDistanceAPR(OwnerID, StayAwayParkX, StayAwayParkY)
		-- never walk toward the owner: only an owner closer than the distance moves us
		if pd >= n - 1 then
			if GetDistanceAPR(MyID, StayAwayParkX, StayAwayParkY) <= 1 then
				StayAwayTries = 0
				return false
			end
			destx, desty = StayAwayParkX, StayAwayParkY
		else
			StayAwayParkX, StayAwayParkY = 0, 0 -- the owner left the spot: park again
		end
	end
	if destx == nil then
		if od >= n - 1 then
			-- far enough (the owner may have walked away): stay; normal following only
			-- resumes beyond the move bounds
			StayAwayTries = 0
			if StayAwayHold == 1 then
				StayAwayParkX, StayAwayParkY = mx, my
			end
			return false
		else
			local ox, oy = GetV(V_POSITION, OwnerID)
			local dx, dy = mx - ox, my - oy
			if dx == 0 and dy == 0 then
				dx = 1
			end
			local a = math.rad(StayAwayAngles[StayAwayTries % #StayAwayAngles + 1])
			local len = math.sqrt(dx * dx + dy * dy)
			local ux, uy = dx / len, dy / len
			local rx = ux * math.cos(a) - uy * math.sin(a)
			local ry = ux * math.sin(a) + uy * math.cos(a)
			local m = math.max(math.abs(rx), math.abs(ry))
			destx = math.floor(ox + rx / m * n + 0.5)
			desty = math.floor(oy + ry / m * n + 0.5)
		end
	end
	if GetV(V_MOTION, MyID) == MOTION_MOVE then
		return true
	end
	StayAwayTries = StayAwayTries + 1
	if StayAwayTries > 2 * #StayAwayAngles then
		-- can't reach it (walls?): follow normally for a while
		StayAwayTries = 0
		StayAwayRetryTick = GetTick() + 10000
		StayAwayParkX, StayAwayParkY = 0, 0
		return nil
	end
	MyDestX, MyDestY = destx, desty
	Move(MyID, destx, desty)
	return true
end
function IsToRight(id1,id2)
	local x1,y1=GetV(V_POSITION,id1)
	local x2,y2=GetV(V_POSITION,id2)
	if (x1+1==x2 and y1==y2) then
		return 1
	else
		return 0
	end
end

function	GetDistanceP (x1,y1,x2,y2)
	if (x1 == -1 or x2 == -1) then
		return 999
	end
	return math.floor(math.sqrt((x1-x2)^2+(y1-y2)^2))
end

-- GetV(V_POSITION, id), read once per actor per AI() call: actors only move between ticks.
-- AI() empties ActorPosCache at the start of every tick.
ActorPosCache = {}
function GetPos(id)
	if id == nil then
		return -1, -1
	end
	local p = ActorPosCache[id]
	if p == nil then
		local x, y = GetV(V_POSITION, id)
		p = {x, y}
		ActorPosCache[id] = p
	end
	return p[1], p[2]
end

-- Motion and target of another actor, read once per actor per AI() call like GetPos.
-- AI() empties both caches at the start of every tick.
ActorMotionCache = {}
ActorTargetCache = {}
function GetActorMotion(id)
	if id == nil then
		return GetV(V_MOTION, id)
	end
	local motion = ActorMotionCache[id]
	if motion == nil then
		motion = GetV(V_MOTION, id)
		ActorMotionCache[id] = motion
	end
	return motion
end

function GetActorTarget(id)
	if id == nil then
		return GetV(V_TARGET, id)
	end
	local target = ActorTargetCache[id]
	if target == nil then
		target = GetV(V_TARGET, id)
		ActorTargetCache[id] = target
	end
	return target
end

function	GetDistanceA (id1, id2)
	local x1, y1 = GetPos(id1)
	local x2, y2 = GetPos(id2)
	if (x1 == -1 or x2 == -1) then
		return 999
	end
	return GetDistance (x1,y1,x2,y2)
end

function	GetDistanceAP (id1, x2,y2)
	local x1, y1 = GetPos(id1)
	if (x1 == -1 or x2 == -1) then
		return 999
	end
	return GetDistance (x1,y1,x2,y2)
end

function	GetDistancePR (x1,y1,x2,y2)
	if (x1 == -1 or x2 == -1) then
		return 999
	end
	return math.max(math.abs(x1-x2),math.abs(y1-y2))
end

function GetDistanceAR(id1,id2)
	local x1, y1 = GetPos(id1)
	local x2, y2 = GetPos(id2)
	if (x1 == -1 or x2 == -1) then
		return 999
	end
	return math.max(math.abs(x1-x2),math.abs(y1-y2))
end

function	GetDistanceAPR (id1, x2,y2)
	local x1, y1 = GetPos(id1)
	if (x1 == -1 or x2 == -1) then
		return 999
	end
	return math.max(math.abs(x1-x2),math.abs(y1-y2))
end






function BetterMoveToOwner(myid,range)
	if (range==nil) then
		range=1
	end
	local x,y = GetV(V_POSITION,myid)
	local ox,oy = GetV(V_POSITION,OwnerID)
	local destx,desty=0,0
	if (x > ox+range) then
		destx=ox+range
	elseif (x < ox - range) then
		destx=ox-range
	else
		destx=x
	end
	if (y > oy+range) then
		desty=oy+range
	elseif (y < oy - range) then
		desty=oy-range
	else
		desty=y
	end
	MyDestX,MyDestY=destx,desty
	Move(myid,MyDestX,MyDestY)
	return
end
function BetterMoveToOwnerXY(myid,range)
	if (range==nil) then
		range=1
	end
	local x,y = GetV(V_POSITION,myid)
	local ox,oy = GetV(V_POSITION,OwnerID)
	local destx,desty=0,0
	if (x > ox+range) then
		destx=ox+range
	elseif (x < ox - range) then
		destx=ox-range
	else
		destx=x
	end
	if (y > oy+range) then
		desty=oy+range
	elseif (y < oy - range) then
		desty=oy-range
	else
		desty=y
	end
	return destx,desty
end
function BetterMoveToLoc(myid,range,ox,oy)
	if (range==nil) then
		range=1
	end
	local x,y = GetV(V_POSITION,myid)
	--local ox,oy = GetV(V_POSITION,OwnerID)
	local destx,desty=0,0
	if (x > ox+range) then
		destx=ox+range
	elseif (x < ox - range) then
		destx=ox-range
	else
		destx=x
	end
	if (y > oy+range) then
		desty=oy+range
	elseif (y < oy - range) then
		desty=oy-range
	else
		desty=y
	end
	MyDestX,MyDestY=destx,desty
	Move(myid,MyDestX,MyDestY)
	return
end
function BetterMoveToLocXY(myid,range,ox,oy)
	if (range==nil) then
		range=1
	end
	local x,y = GetV(V_POSITION,myid)
	--local ox,oy = GetV(V_POSITION,OwnerID)
	local destx,desty=0,0
	if (x > ox+range) then
		destx=ox+range
	elseif (x < ox - range) then
		destx=ox-range
	else
		destx=x
	end
	if (y > oy+range) then
		desty=oy+range
	elseif (y < oy - range) then
		desty=oy-range
	else
		desty=y
	end
	
	return destx,desty
end

function	GetOwnerPosition (id)
	return GetV (V_POSITION,GetV(V_OWNER,id))
end

function	GetDistanceFromOwner (id)
	local x1, y1 = GetOwnerPosition (id)
	local x2, y2 = GetV (V_POSITION,id)
	if (x1 == -1 or x2 == -1) then
		return -1
	end
	return GetDistance (x1,y1,x2,y2)
end

function	IsOutOfSight (id1,id2)
	local x1,y1 = GetPos(id1)
	local x2,y2 = GetPos(id2)
	if (x1 == -1 or x2 == -1 or id1==-1 or id2==-1) then
		return true
	end
	local d = GetDistancePR(x1,y1,x2,y2)
	if d > 20 then
		return true
	else
		return false
	end
end


function	IsInAttackSight (myid,target,skill,level)
	if (skill==nil) then
		skill=MySkill
		level=MySkillLevel
	elseif (level==nil) then
		logappend("AAI_ERROR","IsInAttackSight called with nil level but skill is not nil. State:"..MyState.." skill "..skill)
	end
	local x1,y1 = GetPos(myid)
	local x2,y2 = GetPos(target)
	if (x1 == -1 or x2 == -1) then
		return false
	end
	local d		= GetDistance (x1,y1,x2,y2)
	local a     = AttackRange(myid,skill,level)
	if a >= d then
		return true;
	else
		return false;
	end
end



function AttackRange(myid,skill,level)
	if (skill==nil or level== nil) then
		if skill==nil or level==nil then
			logappend("AAI_ERROR","AttackRange called with invalid arguments State:"..MyState.." MySkill "..MySkill.." MySkillLevel"..MySkillLevel.." skill: "..formatval(skill).." level: "..formatval(level))
		end
		skill=MySkill
		level=MySkillLevel
	end
	local a     = 0
	if (skill == 0) then
		local mertype=GetMerType(myid)
		if (mertype==nil) then
			mertype=-1
		end
		if (mertype == -1) then
			a     = 1
		elseif (mertype > 10 and mertype < 21) then
			a     = 2 --spear mercenary
		else
			a     = GetV(V_ATTACKRANGE,myid)
		end
	--elseif (skill==MS_BOWLINGBASH) then
	--	a	= 1
	else
		a = GetSkillInfo(skill,2,level)
		if a==nil then
			if TraceAIEnabled ~= 0 then TraceAI("AttackRange() cannot get range for skill "..formatval(skill).." level "..formatval(level)) end
		end
	end
	if level == nil then
		logappend("AAI_ERROR","AttackRange called with nil level, skill = "..skill.." "..MyState)
	end
	if TraceAIEnabled ~= 0 then TraceAI("Attack Sight - skill:"..skill.."level: "..level.." Range:"..a) end 
	return a
end

function Closer(id,ox,oy)
	local x,y=GetV(V_POSITION,id)
	local newx,newy=0,0
	if (ox==x) then
		newx=x
	elseif (ox > x) then
		newx=ox-1
	else
		newx=ox+1
	end
	if (oy==y) then
		newy=y
	elseif (oy > y) then
		newy=oy-1
	else
		newy=oy+1
	end
	return newx,newy
end




-- free: the caller explicitly wants this target reached (a commanded fight), so AdjustStandPoint
-- may pick a cell outside the owner's move bounds
function GetStandPoint(myid,target,skill,level,alt,free)
	local r=AttackRange(myid,skill,level)
	if GetDistanceA(myid,target) <= r then
		logappend("AAI_ERROR","GetStandPoint called while within range")
		return GetV(V_POSITION,MyID)
	end
	local tx,ty=GetV(V_POSITION,target)
	local x,y=-1,-1
	if _VERSION=="Lua 5.1" and myid==MyID and (alt==nil or alt==0) then
		x,y=GetV(V_POSITION_APPLY_SKILLATTACKRANGE,target,skill,level)
	end
	if skill==0 or skill==nil or (tx==x and ty==y) or (tx < 1 or ty < 1) or math.floor(GetDistanceAP(target,x,y)) > r then -- Use normal closest call, since V_POSITION_APPLY_SKILLATTACKRANGE doesn't work for non-skills, or has given us clearly bogus standpoint for skill.
		x,y=Closest(myid,tx,ty,r,alt)
	end
	return AdjustStandPoint(x,y,tx,ty,r,alt,free)
end

function AdjustStandPoint (x,y,tx,ty,r,alt,free)
	if _VERSION=="Lua 5.1" then
		-- Now we need to make sure x and y are not on occupied cells, because of the changes to the client
		local bounds=GetMoveBounds()
		local logstring=""
		if (alt==nil) then
			logstring=logstring.."x,y"..x..","..y.." tx,ty"..tx..","..ty.." r "..r.."alt nil bounds "..bounds.." | "
		else 
			logstring=logstring.."x,y"..x..","..y.." tx,ty"..tx..","..ty.." r "..r.."alt "..alt.." bounds "..bounds.." | "
		end
		local i=0
		
		-- a commanded fight ignores the move bounds: the owner may be weak and want the homunculus
		-- to fight away from him (CommandedFightStay)
		while (TakenCells[CellKey(x, y)] or (not free and GetDistanceAPR(OwnerID,x,y) > bounds)) do
			i=i+1
			if (TakenCells[CellKey(x, y)]) then
				logstring=logstring.."i="..i.."tc="..TakenCells[CellKey(x, y)].."d ".. GetDistanceAPR(OwnerID,x,y).." :"
			else 
				logstring=logstring.."i="..i.."tc= nil d ".. GetDistanceAPR(OwnerID,x,y).." :"
			end
			if r==1 then
				if alt==nil or alt==0 then
					x,y=AdjustCW(x,y,tx,ty)
					logstring=logstring.."CW "..x..","..y
				elseif alt==1 then
					x,y=AdjustCCW(x,y,tx,ty)
					logstring=logstring.."CCW "..x..","..y
				else --alt=2
					x,y=AdjustOpp(x,y,tx,ty)
					logstring=logstring.."OPP "..x..","..y
					alt=0
				end
				if i > 7 then
					logappend("AAI_CLOSEST","AdjustStandPoint() FAILED  logstring="..logstring)

		if TraceAIEnabled ~= 0 then TraceAI("AdjustStandPoint() FAILED logstring="..logstring) end
					return -1,-1
				end
			else
				if alt==nil or alt==0 then
					x,y=AdjustCWr(x,y,tx,ty,r)
					logstring=logstring.."CWr "..x..","..y
				elseif alt==1 then
					x,y=AdjustCCWr(x,y,tx,ty,r)
					logstring=logstring.."CCWr "..x..","..y
				else --alt=2
					x,y=x*-1,y*-1
					logstring=logstring.."Opp R "..x..","..y
					alt=0
				end
				if i > 7 then
					logappend("AAI_CLOSEST","AdjustStandPoint() FAILED  logstring="..logstring)
					return -1,-1
				end
			end
		end
		logappend("AAI_CLOSEST","AdjustStandPoint() returned "..x.." , "..y.." logstring="..logstring)
	end
	return x,y
end

function Closest(myid,ox,oy,range,alt)
	local x,y=GetV(V_POSITION,myid)
	local dx,dy=ox-x,oy-y
	local newx,newy=0,0
	local logstring="x,y"..x..","..y.." ox,oy"..ox..","..oy
	if range > 1 then
		logstring=logstring.."range > 1 "
		local dist=math.sqrt(dx^2+dy^2)
		if (dist < range) then
			newx,newy=x,y
			logstring=logstring.."dist < range new"..newx..","..newy.." "
		else
			local factor=range/dist
			local xoff=(dx-absceil(dx*factor))
			local yoff=(dy-absceil(dy*factor))
			newx,newy=x+xoff,y+yoff
			logstring=logstring.."dist > range new" ..newx..","..newy.." factor:"..factor.." "
		end
		-- This routine tries to find an adjacent cell to the closest cell that will be close enough - to address unwalkable cells near where retainer wants to walk (think: pebbles in thors)
		
		if (alt ~= nil) then
			logstring=logstring.."alt not nil"..alt.." "
			if (alt==1) then
				if (x > ox) then
					newx=newx-1
				elseif (x < ox) then
					newx=newx+1
				else
					alt=2
				end
			end
			if (alt==2) then
				if (y > oy) then
					newy=newy-1
				elseif (y < oy) then
					newy=newy+1
				else
					alt=3
				end
			end
		
			--if (alt==4) then -- This seems to cause more problems than it solves, set to 4 to prevent from running
			--	if (x > ox) then
			--		newx=newx-1
			--		newy=newy+1
			--	elseif (x < ox) then
			--		newx=newx+1
			--		newy=newy+1
			--	elseif (y > oy) then
			--		newy=newy-1
			--		newx=newx+1
			--	else 	
			--		newy=newy+1
			--		newx=newx+1
			--	end
			--end
			logstring=logstring.."end of alt sequence new"..newx..","..newy.." alt "..alt.." "
		end
		--xxx,yyy=GetV(V_POSITION,target)
		--TraceAI("alt is: "..GetDistance(xxx,yyy,newx,newy).." "..xxx..","..yyy.." "..newx..","..newy.."MyPos: "..x..","..y) 	
	else -- simplified, better closest point for melee. 
		logstring=logstring.."range = 1 d"..dx..","..dy.." o"..ox..","..oy.." "
		if dx > 0 then
			newx=ox-1
		elseif dx < 0 then
			newx=ox+1
		else -- dx = 0
			newx=x
		end
		if dy > 0 then
			newy=oy-1
		elseif dy < 0 then
			newy=oy+1
		else -- dy = 0
			newy=y
		end
		logstring=logstring.."new"..newx..","..newy.." "
		if alt~=nil then
			if alt==1 then
				newx,newy=AdjustCW(newx,newy,ox,oy)
				logstring=logstring.."adjust cw"..newx..","..newy.." "
			else
				newx,newy=AdjustCCW(newx,newy,ox,oy)
				logstring=logstring.."adjust ccw"..newx..","..newy.." "
			end
		end
	end
	local logalt="nil"
	if alt~=nil then
		logalt=alt
	end
	if newx<=0 or newy<=0 then 
		logappend("AAI_ERROR","Closest() Failure!"..newx.." , "..newy.." alt ="..logalt.." logstring="..logstring)
	end
	logappend("AAI_CLOSEST","Closest() returned "..newx.." , "..newy.." alt ="..logalt.." logstring="..logstring)
	return newx,newy
end

function AdjustCW(x,y,ox,oy)
	local newx,newy,dy,dx
	if x==ox then
		if y==oy then --stacked!? Unstack!
			newx,newy=ox+1,oy
		else
			dy=y-oy
			newx=x+absunit(dy)
			newy=y
		end
	elseif y==oy then
		dx=x-ox
		newy=y-absunit(dx)
		newx=x
	elseif y>oy then
		if x>ox then
			newy=y-1
			newx=x
		else
			newy=y
			newx=x+1
		end
	else -- y<oy
		if x>ox then
			newx=x-1
			newy=y
		else
			newx=x
			newy=y+1
		end
	end
	return newx,newy
end
function AdjustCCW(x,y,ox,oy)
	local newx,newy,dx,dy
	if x==ox then
		if y==oy then --stacked!? Unstack!
			newx,newy=ox-1,oy
		else
			dy=y-oy
			newx=x-absunit(dy)
			newy=y
		end
	elseif y==oy then
		dx=x-ox
		newy=y+absunit(dx)
		newx=x
	elseif y>oy then
		if x>ox then
			newy=y
			newx=x-1
		else
			newy=y-1
			newx=x
		end
	else -- y<oy
		if x>ox then
			newx=x
			newy=y+1
		else
			newx=x+1
			newy=y
		end
	end
	return newx,newy
end

function AdjustCWr(x,y,ox,oy,r)
	if r==1 then
		return AdjustCW(x,y,ox,oy)
	end
	local newx,newy,dy,dx
	dx,dy=x-ox,y-oy
	if math.abs(dx) == math.abs(dy)  then --we're on a diagonal, this could be a problem, so let's get off it!
		if dx < 0 then
			if dy < 0 then
				newx=x+1
				newy=y
			else
				newx=x
				newy=y-1
			end
		elseif dx > 0 then
			if dy < 0 then
				newy=y+1
				newx=x
			else
				newx=x-1
				newy=y
			end
		else --stacked, which should NEVER HAPPEN but has somehow happened anyway
			newx=x+1
			newy=y+1
			logappend("AAI_ERROR","AdjustCWr called with x,y=ox,oy - this can't happen!")
		end
	else
		if math.abs(dx) < math.abs(dy) then --north or south quadrant
			if dy < 0 then -- south quadrant
				newx=x+1
				newy=y+1
			else --north
				newx=x-1
				newy=y-1
			end
		else --east or west quadrant
			if dx < 0 then --west
				newy=y-1
				newx=x+1
			else
				newx=x-1
				newy=y+1
			end
		end
	end

	if (newx-ox==0 and math.abs(newy-oy)==1) or (newy-oy==0 and math.abs(newx-ox)==1) then
		newx,newy=newx*2,newy*2
	end
	return newx,newy
end

function AdjustCCWr(x,y,ox,oy,r)
	if r==1 then
		return AdjustCCW(x,y,ox,oy)
	end
	local newx,newy,dy,dx
	dx,dy=x-ox,y-oy
	if math.abs(dx) == math.abs(dy)  then --we're on a diagonal, this could be a problem, so let's get off it!
		if dx < 0 then
			if dy < 0 then
				newx=x
				newy=y+1
			else
				newx=x+1
				newy=y
			end
		elseif dx > 0 then
			if dy < 0 then
				newy=y
				newx=x-1
			else
				newx=x
				newy=y-1
			end
		else --stacked, which should NEVER HAPPEN but has somehow happened anyway
			newx=x-1
			newy=y-1
			logappend("AAI_ERROR","AdjustCWr called with x,y=ox,oy - this can't happen!")
		end
	else
		if math.abs(dx) < math.abs(dy) then --north or south quadrant
			if dy < 0 then -- south quadrant
				newx=x-1
				newy=y+1
			else --north
				newx=x+1
				newy=y-1
			end
		else --east or west quadrant
			if dx < 0 then --west
				newy=y+1
				newx=x+1
			else
				newx=x-1
				newy=y-1
			end
		end
	end
	if (newx-ox==0 and math.abs(newy-oy)==1) or (newy-oy==0 and math.abs(newx-ox)==1) then
		newx,newy=newx*2,newy*2
	end
	return newx,newy
end

function AdjustOpp(x,y,ox,oy)
	local dx=ox-x
	local dy=oy-y
	return x+2*dx,y+2*dy
end
function ClosestR(myid,target,range,alt)
	local ox,oy=GetV(V_POSITION,target)
	return Closest(myid,ox,oy,range,alt)
end

--###############################   ##   ##
--### LUA 5.1 feature support ###   ##   ##
--###############################   ##   ##


function DiagonalDist(distance)
	return math.floor(math.sqrt(distance*distance))
end

function GetDanceCell(x,y,enemy)
	local enemyx,enemyy=GetV(V_POSITION,enemy)
	if IsInAttackSight(MyID,enemy) == false then --Why is this being called?! 
		logappend("AAI_ERROR","GetDanceCell() called when enemy out of range!" )
		x,y=Closest(MyID,enemyx,enemyy,1)
		return x,y
	end
	local t = math.random(2)
	if t == 1 then
		return AdjustCW(x,y,enemyx,enemyy)
	elseif t == 2 then
		return AdjustCCW(x,y,enemyx,enemyy)
	else 
		return AdjustOpp(x,y,enemyx,enemyy)
	end
end

--[[ --disabled for a simpler dance alog, because you can't dance any ranged attacks at the moment, so optimize for range=1

function GetDanceCell(x,y,enemy)
	distance = GetDistance2(MyID,enemy)
	ex,ey=GetV(V_POSITION,enemy)
	s=(((math.random(2)-1)*2)-1)
	t=(((math.random(2)-1)*2)-1)
	if (GetDistance(x-s,y+t,ex,ey) == distance) then
		return x-s,y+t
	elseif (GetDistance(x,y+t,ex,ey) == distance) then
		return x,y+t
	elseif (GetDistance(x+s,y+t,ex,ey) == distance) then
		return x+s,y+t
	elseif (GetDistance(x-s,y,ex,ey) == distance) then
		return x-s,y
	elseif (GetDistance(x+s,y,ex,ey) == distance) then
		return x+s,y
	elseif (GetDistance(x-s,y-t,ex,ey) == distance) then
		return x-s,y-t
	elseif (GetDistance(x,y-t,ex,ey) == distance) then
		return x,y-t
	else
		return x+s,y-t
	end
	
end
]]--]]
--#########################
--### GetSkill functions###
--#########################

function GetSAtkSkill(myid)
	local htype
	if MyHomunType == ELEANOR and CastSkill ~= 0 then return 0,0 end
	if MyHomunType == ELEANOR and EleanorModeResyncPending == 1 then
		local probe, level = GetEleanorStyleProbe()
		if probe == MH_SONIC_CRAW then return probe, level end
		if EleanorModeResyncPending == 1 then return 0,0 end
	end
	local skill = 0
	local level = 0
	if (IsHomun(myid)==1) then
		htype=MyHomunType
		if htype > 47 then -- it's a Homun S
			if htype==EIRA and UseEiraEraseCutter==1 then
				skill=MH_ERASER_CUTTER
				if EiraEraseCutterLevel==nil then
					level=SkillList[EIRA][MH_ERASER_CUTTER]
				else
					level=EiraEraseCutterLevel
				end
			elseif htype==BAYERI and UseBayeriStahlHorn==1 then
				skill=MH_STAHL_HORN
				if BayeriStahlHornLevel==nil then
					level=SkillList[BAYERI][MH_STAHL_HORN]
				else
					level=BayeriStahlHornLevel
				end
			elseif htype==SERA and UseSeraParalyze==1 then
				skill=MH_NEEDLE_OF_PARALYZE
				if SeraParalyzeLevel==nil then
					level=SkillList[SERA][MH_NEEDLE_OF_PARALYZE]
				else
					level=SeraParalyzeLevel
				end
			elseif htype==ELEANOR and UseEleanorSonicClaw==1 and EleanorMode==FIGHTING_MODE then
				skill=MH_SONIC_CRAW
				if EleanorSonicClawLevel==nil then
					level=SkillList[ELEANOR][MH_SONIC_CRAW]
				else
					level=EleanorSonicClawLevel
				end
			elseif htype==ELEANOR and UseEleanorTinderBreaker==1 and EleanorMode==GRAPPLING_MODE then
				skill=MH_TINDER_BREAKER
				if EleanorTinderBreakerLevel==nil then
					level=SkillList[ELEANOR][MH_TINDER_BREAKER]
				else
					level=EleanorTinderBreakerLevel
				end
			end
		end
		if htype == ELEANOR and (skill == MH_SONIC_CRAW or skill == MH_TINDER_BREAKER) then
			local comboEnabled = AutoComboMode == 2 or Berserk_ComboAlways == 1
			if AutoComboMode == 1 and MyEnemy ~= 0 then
				local tactic = GetTact(TACT_SKILLCLASS, MyEnemy)
				comboEnabled = comboEnabled or (skill == MH_SONIC_CRAW and (tactic == CLASS_COMBO_1 or tactic == CLASS_COMBO_2))
					or (skill == MH_TINDER_BREAKER and tactic > 5)
			end
			if comboEnabled and MySpheres < AutoComboSpheres then
				return 0,0
			end
		end
		if level ~=0 and IsSkillReady(skill) then
			return skill,level
		end
	end
	return 0,0
end

function GetComboSkill(myid)
	local htype
	if CastSkill ~= 0 then return 0,0 end
	if MyHomunType == ELEANOR and EleanorModeResyncPending == 1 then return 0,0 end
	local skill = 0
	local level = 0
	if (IsHomun(myid)==1) then
		htype=MyHomunType
		if htype==ELEANOR then
			if EleanorMode==FIGHTING_MODE then
				-- a follow-up sent at a monster that just died is refused by the server
				local targetGone = MyEnemy ~= nil and MyEnemy > 0 and GetV(V_MOTION,MyEnemy) == MOTION_DEAD
				-- Follow-ups ignore the sphere estimate: it only decides when a chain starts, and a
				-- refused follow-up just ends the chain (the estimate is left alone)
				if not targetGone and ComboSCTimeout > GetTick() and GetTick() >= ComboFollowAt and IsSkillReady(MH_SILVERVEIN_RUSH, true) then
					skill=MH_SILVERVEIN_RUSH
					if EleanorSilverveinLevel==nil then
						level=SkillList[ELEANOR][MH_SILVERVEIN_RUSH]
					else
						level=EleanorSilverveinLevel
					end
				elseif not targetGone and ComboSVTimeout > GetTick() and GetTick() >= ComboFollowAt and IsSkillReady(MH_MIDNIGHT_FRENZY, true) then
					skill=MH_MIDNIGHT_FRENZY
					if EleanorMidnightLevel==nil then
						level=SkillList[ELEANOR][MH_MIDNIGHT_FRENZY]
					else
						level=EleanorMidnightLevel
					end
				end
			end
		end
		if level ~=0 then
			return skill,level
		end
	end
	return 0,0
end

function GetGrappleSkill(myid)
	local htype
	if CastSkill ~= 0 then return 0,0 end
	if MyHomunType == ELEANOR and EleanorModeResyncPending == 1 then
		local probe, level = GetEleanorStyleProbe()
		if probe == MH_TINDER_BREAKER then return probe, level end
		if EleanorModeResyncPending == 1 then return 0,0 end
	end
	local skill = 0
	local level = 0
	if (IsHomun(myid)==1) then
		htype=MyHomunType
		if htype==ELEANOR and EleanorMode==GRAPPLING_MODE then
			-- AutoComboSpheres decides when to start the chain (Tinder Breaker); a started chain only
			-- needs the spheres the next skill costs (CBC 1, EQC 2), or the server refuses it
			if ComboSCTimeout > GetTick() and GetTick() >= ComboFollowAt and UseEleanorCBC == 1 and IsSkillReady(MH_CBC) then
				skill=MH_CBC
				if EleanorCBCLevel==nil then
					level=SkillList[ELEANOR][MH_CBC]
				else
					level=EleanorCBCLevel
				end
			elseif ComboSVTimeout > GetTick() and GetTick() >= ComboFollowAt and UseEleanorEQC == 1 and IsSkillReady(MH_EQC) then
				skill=MH_EQC
				if EleanorEQCLevel==nil then
					level=SkillList[ELEANOR][MH_EQC]
				else
					level=EleanorEQCLevel
				end
			elseif MySpheres >= AutoComboSpheres and UseEleanorTinderBreaker == 1 and IsSkillReady(MH_TINDER_BREAKER)
				and not (ComboSCTimeout > GetTick() or ComboSVTimeout > GetTick()) then
				skill=MH_TINDER_BREAKER
				if EleanorTinderBreakerLevel==nil then
					level=SkillList[ELEANOR][MH_TINDER_BREAKER]
				else
					level=EleanorTinderBreakerLevel
				end
			end
		end
		if level ~=0 then
			return skill,level
		end
	end
	return 0,0
end

function GetAtkSkill(myid)
	local skill = 0
	local level = 0
	if (IsHomun(myid)==1) then
		local homuntype=GetHomunBaseType(myid)
		if (homuntype==VANILMIRTH) and (UseVanilCaprice~=0) then
			skill=HVAN_CAPRICE
			if GetTick() < AutoSkillCooldown[skill] then
				level=0
				skill=0
			elseif (VanCapriceLevel==nil) then
				level=SkillList[VANILMIRTH][HVAN_CAPRICE]
			else
				level=VanCapriceLevel
			end
		elseif (homuntype==VANILMIRTH) and (UseVanilSelfDestruct~=0) then
			skill=HVAN_SELFDESTRUCT
			if GetTick() < AutoSkillCooldown[skill] then
				level=0
				skill=0
			else
				level=SkillList[VANILMIRTH][HVAN_SELFDESTRUCT]
			end
		elseif	(homuntype==FILIR) and (UseFilirMoon~=0) then
			skill=HFLI_MOON
			if GetTick() < AutoSkillCooldown[skill] then
				level=0
				skill=0
			elseif (FilirMoonlightLevel~=nil) then
				level=FilirMoonlightLevel
			elseif (FilerMoonlightLevel==nil) then
				level=SkillList[FILIR][HFLI_MOON]
			else
				level=FilerMoonlightLevel
			end
		end		
		if level ~=0 then
			return skill,level
		end
	else
		for i,v in ipairs(AtkSkillList) do
			level = SkillList[MercType][v]
			if level ~= nil then
				skill=v
				return skill,level
			end
		end
	end
	return 0,0
end

function GetPushbackSkill(myid)
	if (IsHomun(myid)==1) then
		return 0,0
	else
		for i,v in ipairs(PushSkillList) do
			level = SkillList[MercType][v]
			if level ~= nil then
				skill=v
				return skill,level
			end
		end
	end
	return 0,0
end


function GetDebuffSkill(myid)
	local skill, level = 0, 0
	if (IsHomun(myid)==1) then
		if MyHomunType==EIRA and UseEiraSilentBreeze==1 and IsSkillReady(MH_SILENT_BREEZE) then
			skill=MH_SILENT_BREEZE
			if EiraSilentBreezeLevel==nil then
				level=SkillList[EIRA][MH_SILENT_BREEZE]
			else
				level=EiraSilentBreezeLevel
			end
			return skill,level
		elseif MyHomunType==DIETER and UseDieterVolcanicAsh==1 then
			skill=MH_VOLCANIC_ASH
			level=SkillList[DIETER][MH_VOLCANIC_ASH]
			local t = GetTick()
			if (AshTimeout[1] < t or AshTimeout[2] < t or AshTimeout[3] < t) then
				return skill,level
			else 
				return 0,0
			end
		end
	else
		for i,v in ipairs(DebuffSkillList) do
			level = SkillList[MercType][v]
			if level ~= nil then
				skill=v
				return skill,level
			end
		end
	end
	return 0,0
end

-- The default tactic class (CLASS_S) never selected the minion classes, so Summon Legion was never cast
function LegionClassOK(tactClass)
	return MyHomunType==SERA and UseSeraCallLegion==1
end

function GetMinionSkill(myid)
	local level,skill=0,0
	if (IsHomun(myid)==1) then
		if MyHomunType==SERA and UseSeraCallLegion==1 then
			skill=MH_SUMMON_LEGION
			level=SeraCallLegionLevel or SkillList[SERA][MH_SUMMON_LEGION]
			if TraceAIEnabled ~= 0 then TraceAI("GetMinionSkill "..skill..level) end
			if AutoSkillCooldown[skill]~=nil then
				if GetTick() < AutoSkillCooldown[skill] then -- in cooldown
					level=0
					skill=0
				end
			end
			return skill,level
		end
	end
	return 0,0
end

function GetProvokeSkill(myid)
	if (IsHomun(myid)==1) then
		return 0,0
	else
		level=SkillList[MercType][MER_PROVOKE]
		if level ~=nil then
			return MER_PROVOKE,level
		end
	end
	return 0,0
end

function GetSacrificeSkill(myid)
	level=SkillList[MercType][ML_DEVOTION]
	if level ~=nil then
		return ML_DEVOTION,level
	end
	return 0,0
end

function GetMobSkill(myid)
	local htype
	local skill = 0
	local level = 0
	if (IsHomun(myid)==1) then
	
		htype=MyHomunType
		if htype <17 then
			skill=0
		else -- it's a homun s
			if htype==EIRA and UseEiraXenoSlasher==1 then
				skill=MH_XENO_SLASHER
				if EiraXenoSlasherLevel==nil then
					level=SkillList[EIRA][MH_XENO_SLASHER]
				else
					level=EiraXenoSlasherLevel
				end
			elseif htype==BAYERI and UseBayeriHailegeStar==1 then
				skill=MH_HEILIGE_STANGE
				if BayeriHailegeStarLevel==nil then
					level=SkillList[BAYERI][MH_HEILIGE_STANGE]
				else
					level=BayeriHailegeStarLevel
				end
			elseif htype==SERA and UseSeraPoisonMist==1 and PoisonMistMode==0 then
				skill=MH_POISON_MIST
				if SeraPoisonMistLevel==nil then
					level=SkillList[SERA][MH_POISON_MIST]
				else
					level=SeraPoisonMistLevel
				end
			elseif htype==DIETER and UseDieterLavaSlide==1 and LavaSlideMode==0 then
				skill=MH_LAVA_SLIDE
				if DieterLavaSlideLevel==nil then
					level=SkillList[DIETER][MH_LAVA_SLIDE]
				else
					level=DieterLavaSlideLevel
				end
			end 
			if AutoSkillCooldown[skill]~=nil then
				if GetTick() < AutoSkillCooldown[skill] then -- in cooldown
					level=0
					skill=0
				end
			end
		end
		return skill,level
	else -- SO MUCH EASIER WHEN LEVEL ISN'T SELECTABLE!!!!
		for i,v in ipairs(MobSkillList) do
			level = SkillList[MercType][v]
			if level ~= nil then
				skill=v
				return skill,level
			end
		end
	end
	return 0,0
end


function	GetQuickenSkill(myid)
	local level = 0
	local skill = 0
	if (IsHomun(myid)==1) then
		local homuntype=GetHomunBaseType(myid)
		if (homuntype==LIF) then
			skill=HLIF_CHANGE
			level=SkillList[LIF][HLIF_CHANGE]
		elseif	(homuntype==FILIR) then
			skill=HFLI_FLEET
			if (FilirFlitLevel==nil) then
				level=SkillList[FILIR][HFLI_FLEET]
			else
				level=FilirFlitLevel
			end
		elseif  (homuntype==AMISTR) and AllowBloodlust == 1 then
			skill=HAMI_BLOODLUST
			level=SkillList[AMISTR][HAMI_BLOODLUST]
		end
	else
		level=SkillList[MercType][MER_QUICKEN]
		if level ~=nil then
			skill=MER_QUICKEN
		end
	end
	-- keep the skill id: callers read skill==0 as "no buff available" and stop trying for good
	if AutoSkillCooldown[skill]~=nil then
		if GetTick() < AutoSkillCooldown[skill] then -- in cooldown
			level=0
		end
	end
	return skill,level
end

function	GetSOffensiveSkill(myid)
	local htype
	local level = 0
	local skill = 0
	local skillopt = 0
	if (IsHomun(myid)==1) then
		htype=MyHomunType
		if (htype==BAYERI and UseBayeriAngriffModus~=0) then
			skill=MH_ANGRIFFS_MODUS
			level = SkillList[BAYERI][MH_ANGRIFFS_MODUS]
			skillopt=UseBayeriAngriffModus
			-- the server refuses Angriffs Modus while Goldene Ferse is up (and vice versa)
			if UseBayeriGoldenPherze~=0 and SDefensiveTimeout > GetTick() then
				level = 0
			end
		elseif	(htype==DIETER and UseDieterMagmaFlow~=0) then
			skill=MH_MAGMA_FLOW
			level = SkillList[DIETER][MH_MAGMA_FLOW]
			skillopt=UseDieterMagmaFlow
		end
		return skill,level,skillopt
	else
		level=SkillList[MercType][MER_BLESSING]
		if level~=nil then
			skill=MER_BLESSING
		else
			level=0
		end
		return skill,level,UseBlessingSelf
	end
end

function	GetSDefensiveSkill(myid)
	local htype
	local level = 0
	local skill = 0
	local skillopt=0
	if (IsHomun(myid)==1) then
		htype=MyHomunType
		if (htype==BAYERI and UseBayeriGoldenPherze~=0) then
			skill=MH_GOLDENE_FERSE
			level = SkillList[BAYERI][MH_GOLDENE_FERSE]
			skillopt=UseBayeriGoldenPherze
			if UseBayeriAngriffModus~=0 and SOffensiveTimeout > GetTick() then
				level = 0
			end
		elseif	(htype==DIETER and UseDieterGraniticArmor~=0) then
			skill=MH_GRANITIC_ARMOR
			level = SkillList[DIETER][MH_GRANITIC_ARMOR]
			skillopt=UseDieterGraniticArmor
		end
		return skill,level,skillopt
	else
		level=SkillList[MercType][MER_KYRIE]
		if level~=nil then
			skill=MER_KYRIE
		else
			level=0
		end
		return skill,level,UseKyrieSelf
	end
	return 0,0,0
end

function	GetSOwnerBuffSkill(myid)
	local htype
	local level = 0
	local skill = 0
	local skillopt = 0
	if (IsHomun(myid)==1) then
		htype=MyHomunType
		if (htype==EIRA and UseEiraOveredBoost~=0) then
			skill=MH_OVERED_BOOST
			level = SkillList[EIRA][MH_OVERED_BOOST]
			skillopt=UseEiraOveredBoost
		elseif	(htype==DIETER and UseDieterPyroclastic~=0) then
			skill=MH_PYROCLASTIC
			if DieterPyroclasticLevel==nil then
				level = SkillList[DIETER][MH_PYROCLASTIC]
			else
				level=DieterPyroclasticLevel
			end
			skillopt=UseDieterPyroclastic
		end
		return skill,level,skillopt
	else
		level=SkillList[MercType][MER_INCAGI]
		if level~=nil then
			skill=MER_INCAGI
		else
			level=0
		end
		return skill,level,UseIncAgiSelf
	end
	return 0,0,0
end

function GetSightOrAoE(myid)
	local htype
	local level = 0
	local skill = 0
	local skillopt = 0
	if (IsHomun(myid)==1) then
		htype=MyHomunType
		if	(htype==DIETER and UseDieterLavaSlide==1 and LavaSlideMode~=0) then
			skill=MH_LAVA_SLIDE
			level = DieterLavaSlideLevel or SkillList[DIETER][MH_LAVA_SLIDE]
			skillopt=LavaSlideMode
		elseif (htype==SERA and PoisonMistMode~=0 and UseSeraPoisonMist==1) then
			skill=MH_POISON_MIST
			level = SeraPoisonMistLevel or SkillList[SERA][MH_POISON_MIST]
			skillopt=PoisonMistMode
		end
	else
		if MercType==2 then
			skill=MER_SIGHT
			level=1
			skillopt=UseAutoSight
		end
	end
	if AutoSkillCooldown[skill]~=nil then
		if GetTick() < AutoSkillCooldown[skill] then -- in cooldown
			level=0
			skill=skill
		end
	end
	-- the AoE is laid at the owner's feet: skip it while the monsters there shrug off its element
	if level ~= 0 and IsHomun(myid)==1 and not AoEElementOK(skill) then
		level=0
	end
	return skill,level,skillopt
end

-- False when every monster near the owner would take less than SkillElementMinRate % from the
-- skill's element (no monster around, or no monster database: true)
function AoEElementOK(skill)
	if UseMobInfo == 0 or MobInfo == nil or SkillElement == nil or SkillElement[skill] == nil then
		return true
	end
	local seen = false
	for k,v in pairs(Targets) do
		if GetDistanceA(OwnerID,k) <= 7 then
			seen = true
			if SkillElementOK(skill,k) then
				return true
			end
		end
	end
	return not seen
end
function	GetGuardSkill(myid)
	local level = 0
	local skill = 0
	if (IsHomun(myid)==1) then
		local homuntype=GetHomunBaseType(myid)
		if (homuntype==LIF) then
			skill=HLIF_AVOID
			if (LifEscapeLevel==nil) then
				level=SkillList[LIF][HLIF_AVOID]
			else
				level=LifEscapeLevel
			end
		elseif (homuntype==AMISTR) then
			skill=HAMI_DEFENCE
			if (AmiBulwarkLevel==nil) then
				level=SkillList[AMISTR][HAMI_DEFENCE]
			else
				level=AmiBulwarkLevel
			end
		elseif (homuntype==FILIR) then
			skill=HFLI_SPEED
			if (FilirAccelLevel==nil) then
				level=SkillList[FILIR][HFLI_SPEED]
			else
				level=FilirAccelLevel
			end
		end
		if AutoSkillCooldown[skill]~=nil and GetTick() < AutoSkillCooldown[skill] then
			level=0 -- in cooldown
		end
		return skill,level
	else
		for i,v in ipairs(GuardSkillList) do
			level = SkillList[MercType][v]
			if level ~= nil then
				skill=v
				return skill,level
			end
		end
	end
	return 0,0
end

function	GetOffensiveOwnerSkill(myid)
	local level = 0
	local skill = 0
	local skillopt = 0
	if (IsHomun(myid)==1) then
		return 0,0,0
	else
		level=SkillList[MercType][MER_BLESSING]
		if level~=nil then
			skill=MER_BLESSING
		else
			level=0
		end
		return skill,level,UseBlessingOwner
	end
end

function	GetDefensiveOwnerSkill(myid)
	local level = 0
	local skill = 0
	local skillopt = 0
	if (IsHomun(myid)==1) then
		local htype=MyHomunType
		if htype==SERA and UseSeraPainkiller~=0 then
			skill = MH_PAIN_KILLER
			level = SkillList[htype][skill]
			skillopt = UseSeraPainkiller
		elseif htype==BAYERI and UseBayeriGoldeneTone~=0 then
			skill = MH_GOLDENE_TONE
			level = BayeriGoldeneToneLevel or SkillList[htype][skill]
			skillopt = UseBayeriGoldeneTone
		else
			return 0,0,0
		end
		-- level 0 = in cooldown (Goldene Tone's 120 s reuse outlasts its 30-120 s buff)
		if not IsSkillReady(skill) then
			level = 0
		end
		return skill,level,skillopt
	else
		level = SkillList[MercType][MER_KYRIE]
		if level~=nil then
			skill=MER_KYRIE
		else
			level=0
		end
		skillopt = UseKyrieOwner
		return skill,level,skillopt
	end
	return 0,0,0
end

function	GetOtherOwnerSkill(myid)
	local level = 0
	local skill = 0
	local skillopt = 0
	if (IsHomun(myid)==1) then
		return 0,0,0
	else
		level=SkillList[MercType][MER_INCAGI]
		if level~=nil then
			skill=MER_INCAGI
		else
			level=0
		end
		return skill,level,UseIncAgiOwner
	end
end



function GetHealingSkill(myid)
	local level = 0
	local skill = 0
	if (IsHomun(myid)==1) then
		if MyHomunType == EIRA and HealOwnerBreeze == 1 then --Handling for Eira silent breeze
			skill=MH_SILENT_BREEZE
			if not IsSkillReady(skill) then
				level=0
			else
				level=EiraSilentBreezeLevel or SkillList[EIRA][MH_SILENT_BREEZE]
			end
			return skill,level
		end
		local homuntype=GetHomunBaseType(myid)
		if (homuntype==LIF) then
			skill=HLIF_HEAL
			if GetTick() < AutoSkillCooldown[skill] then
				level=0
			elseif (LifHealLevel==nil) then
				level=SkillList[LIF][HLIF_HEAL]
			else
				level=LifHealLevel
			end
		elseif homuntype==VANILMIRTH then
			skill=HVAN_CHAOTIC
			if GetTick() < AutoSkillCooldown[skill] then
				level=0
			elseif (VaniChaoticLevel==nil) then
				level=SkillList[VANILMIRTH][HVAN_CHAOTIC]
			else
				level=VaniChaoticLevel
			end
		end
	else
		--currently no merc healing skills
	end
	return skill,level
end

function GetSnipeSkill(myid)
	return GetAtkSkill(myid)
end

-- When several skill types are usable on the same cycle, the higher priority wins.
-- Types not listed (debuff, combo, grapple, minion) are never overridden by damage skills.
SkillTypePriority={}
SkillTypePriority[-1]=-1
SkillTypePriority[MAIN_ATK]=0
SkillTypePriority[S_ATK]=1
SkillTypePriority[CLASS_NEW_S]=2
SkillTypePriority[MOB_ATK]=3
SkillTypePriority[CLASS_NEW_MOB]=4

function SkillTypeOutranks(newtype,curtype)
	local newp=SkillTypePriority[newtype] or 10
	local curp=SkillTypePriority[curtype] or 10
	return newp > curp
end

-- Expected value of casting an attack skill with a SkillDamage entry on target (nil without one):
-- ratio x monsters hit (tactics weight x element rate, as AoE counts) x DEF reduction, divided by
-- the time the AI spends on the cast, or by its SP cost when perSP is true.
function SkillPickScore(skill, level, target, perSP)
	local d = SkillDamage and SkillDamage[skill]
	if d == nil or level == nil or level <= 0 then
		return nil
	end
	local ratio = math.max(1, d[1] + d[2] * level * SkillDamageBaseLevel / d[3])
	local hits = AoEMobWeight(skill, target)
	if GetSkillAoESize(skill, level) ~= nil then
		local mobmode = 0
		if AutoMobMode == 2 then
			mobmode = 1
		end
		hits = math.max(hits, GetMobCount(skill, level, target, mobmode))
	end
	local defrate = 1
	if d[4] == 1 and UseMobInfo ~= 0 then
		local info = GetMobInfo(target)
		if info ~= nil and info[7] ~= nil then
			-- Renewal hard DEF: damage x (4000 + DEF) / (4000 + DEF x 10)
			defrate = (4000 + info[7]) / (4000 + 10 * info[7])
		end
	end
	local cost
	if perSP then
		cost = GetSkillInfo(skill, 3, level)
	else
		cost = (AutoSkillDelay or 0) + GetSkillInfo(skill, 4, level)
			+ GetSkillInfo(skill, 5, level) * (CastTimeRatio or 1) + GetSkillInfo(skill, 6, level)
	end
	return ratio * hits * defrate / math.max(cost, 1)
end

-- True when SP is low enough that skills should be compared by damage per SP
function SkillPickBySP()
	local maxsp = GetV(V_MAXSP, MyID)
	return maxsp > 0 and GetV(V_SP, MyID) * 100 < maxsp * (SkillPickLowSPPercent or 0)
end

-- Whether candidate newc ({type, skill, level}) should replace the current pick cur, both cast at
-- their level capped to levelcap. Damage skills with SkillDamage entries are compared by
-- SkillPickScore; anything else falls back to the skill-type order.
function PickBetterSkill(newc, cur, target, levelcap)
	local function isDamageType(t)
		return t ~= -1 and SkillTypePriority[t] ~= nil
	end
	if not isDamageType(newc[1]) or not isDamageType(cur[1]) then
		return SkillTypeOutranks(newc[1], cur[1])
	end
	local function castLevel(c)
		if IsMobSkillType(c[1]) and AoEFixedLevel == 1 then
			return c[3]
		end
		return math.min(c[3], levelcap)
	end
	local perSP = SkillPickBySP()
	local newscore = SkillPickScore(newc[2], castLevel(newc), target, perSP)
	local curscore = SkillPickScore(cur[2], castLevel(cur), target, perSP)
	if newscore == nil or curscore == nil then
		return SkillTypeOutranks(newc[1], cur[1])
	end
	return newscore > curscore
end

function IsMobSkillType(skilltype)
	return skilltype==MOB_ATK or skilltype==CLASS_NEW_MOB
end

local offensiveCastSkills = {}
local castInterruptCounts = {}
local castInterruptUntil = {}

function IsOffensiveCastSkill(skill)
	return offensiveCastSkills[skill] == true
end

function RecordOffensiveCastResult(skill, level, success, interrupted)
	if IsHomun(MyID) ~= 1 or not offensiveCastSkills[skill] or CastInterruptLimit == 0
		or GetSkillInfo(skill, 4, level) + GetSkillInfo(skill, 5, level) == 0 then
		return
	end
	if success then
		castInterruptCounts[skill] = nil
	elseif interrupted then
		local count = (castInterruptCounts[skill] or 0) + 1
		castInterruptCounts[skill] = count
		if count >= CastInterruptLimit then
			castInterruptCounts[skill] = nil
			castInterruptUntil[skill] = GetTick() + CastInterruptPause
			logappend("AAI_ERROR", "Offensive cast backoff: pausing " .. FormatSkill(skill, level)
				.. " for " .. CastInterruptPause .. " ms after " .. count .. " counted cast failures.")
		end
	end
end

function IsOffensiveCastPaused(skill)
	return CastInterruptLimit ~= 0 and castInterruptUntil[skill] ~= nil and GetTick() < castInterruptUntil[skill]
end

function IsSkillReady(skill, ignoreSpheres)
	if IsOffensiveCastPaused(skill) then
		return false
	end
	if AutoSkillCooldown~=nil and AutoSkillCooldown[skill]~=nil and GetTick() < AutoSkillCooldown[skill] then
		return false
	end
	-- without enough spirit spheres the server only answers "Skill failed"
	local sphereCost = SkillSphereCost and SkillSphereCost[skill]
	if not ignoreSpheres and sphereCost ~= nil and MySpheres < sphereCost then
		return false
	end
	return true
end

-- Castling swaps places with the owner; true when a cast now would not just be refused
function CanCastle()
	if not IsSkillReady(HAMI_CASTLE) or GetTick() <= AutoSkillTimeout then
		return false
	end
	local level = GetCastableSkillLevel(HAMI_CASTLE, 5)
	return level > 0 and GetV(V_SP,MyID) > GetSkillInfo(HAMI_CASTLE,3,level)
end

function GetSkillAoESize(skill,level)
	local aoeinfo=SkillAOEInfo[skill]
	if aoeinfo==nil or type(aoeinfo[1])~="table" then
		return nil
	end
	local size=aoeinfo[1][level]
	if size==nil then
		size=aoeinfo[1][#aoeinfo[1]]
	end
	return size
end

function IsCasterCenteredAoE(skill)
	local aoeinfo=SkillAOEInfo[skill]
	if aoeinfo~=nil and aoeinfo[2]==1 then
		return true
	end
	return GetSkillInfo(skill,7)==0
end

-- Decides whether an AoE skill is worth casting on target this cycle
function ShouldUseMobSkill(skill,level,target,tact_skillclass)
	local size=GetSkillAoESize(skill,level)
	if size~=nil and IsCasterCenteredAoE(skill) and GetDistanceAR(MyID,target) > (size-1)/2 then
		return false -- the current target would not even be hit
	end
	if tact_skillclass==CLASS_MOB then
		return true
	end
	local mobmode=0
	if AutoMobMode==2 then
		mobmode=1
	end
	local count = GetMobCount(skill,level,target,mobmode)
	-- element weights are fractions (fire on Water 1 = 0.9): with AutoMobCount 1, any monster hit is enough
	local needed = AutoMobCount
	if needed <= 1 and count > 0 then
		needed = 0
	end
	if count < needed and not EleanorLoneTofrWorthIt(skill, count, target) then
		return false
	end
	-- Bayeri: his DEF-ignoring area skills (Heilige Stange/Pferd) only beat Stahl Horn on a pair of
	-- monsters when their DEF is high (homun_bench.py: break-even near DEF 110); 3+ always win
	if MyHomunType == BAYERI and (skill == MH_HEILIGE_STANGE or skill == MH_HEILIGE_PFERD) and count < BAYERI_PACK_SKILL_FULL_COUNT then
		local info = GetMobInfo(target)
		if info ~= nil and info[7] ~= nil and info[7] < BAYERI_PAIR_MIN_DEF then
			return false
		end
	end
	return true
end

function GetTargetedSkills(myid)
	local s,l,Mainatk,Satk,ComboAtk,GrappleAtk,Mobatk,Debuffatk,Minionatk,NewSAtk,NewMobatk
	s,l=GetAtkSkill(myid)
	Mainatk={MAIN_ATK,s,l}
	s,l=GetSAtkSkill(myid)
	Satk={S_ATK,s,l}
	s,l=GetComboSkill(myid)
	ComboAtk={COMBO_ATK,s,l}
	s,l=GetGrappleSkill(myid)
	GrappleAtk={GRAPPLE_ATK,s,l}
	s,l=GetMobSkill(myid)
	Mobatk={MOB_ATK,s,l}
	s,l=GetDebuffSkill(myid)
	Debuffatk={DEBUFF_ATK,s,l}
	s,l=GetMinionSkill(myid)
	Minionatk={MINION_ATK,s,l}
	s,l=GetNewSAtkSkill(myid)
    NewSAtk={CLASS_NEW_S,s,l}
	s,l=GetNewMobSkill(myid,MyEnemy,GetTact(TACT_SKILLCLASS,MyEnemy))
    NewMobatk={CLASS_NEW_MOB,s,l}
	local result={Mainatk,Satk,ComboAtk,GrappleAtk,Mobatk,Debuffatk,Minionatk,NewSAtk,NewMobatk}
	for _, candidate in ipairs(result) do
		-- Score/range/SP checks must see the level that can actually be requested. In particular,
		-- a temporarily suppressed skill must not win selection and starve usable alternatives.
		if candidate[2] ~= 0 and candidate[3] ~= nil and candidate[3] > 0 then
			candidate[3] = GetCastableSkillLevel(candidate[2], candidate[3])
			if candidate[3] <= 0 then candidate[2] = 0 end
		end
		if candidate[2] ~= 0 and candidate[2] ~= MH_SONIC_CRAW and candidate[2] ~= MH_TINDER_BREAKER
			and (candidate[1] == MAIN_ATK or candidate[1] == S_ATK
			or IsMobSkillType(candidate[1]) or candidate[1] == CLASS_NEW_S) then
			offensiveCastSkills[candidate[2]] = true
			if IsOffensiveCastPaused(candidate[2]) then
				candidate[2], candidate[3] = 0, 0
			end
		end
	end
	return result
end

function GetSkillInfo(skill,info,level)
	if skill~=nil and info~=nil then
		if SkillInfo[skill]~=nil then
			local t=SkillInfo[skill][info]
			if t~=nil then
				if level ==nil and type(t)=="table" then
					logappend("AAI_ERROR","Attempted to call GetSkillInfo() with only 2 arguments "..skill.." "..info)
					if type(t)~="table" and t~=nil then
						return t
					else
						return -1
					end
				elseif type(t)~="table" then
					return t
				elseif SkillInfo[skill][info][level]~=nil then
					return SkillInfo[skill][info][level]
				else
					logappend("AAI_ERROR","GetSkillInfo(): No skill info type "..info.." found for this level "..FormatSkill(skill,level))
					if info==2 then
						local r=0
						if (_VERSION=="Lua 5.1") then
							r=GetV(V_SKILLATTACKRANGE_LEVEL,MyID,skill,level)
						else
							r=GetV(V_SKILLATTACKRANGE,MyID,skill)
						end
						logappend("AAI_ERROR","GetSkillInfo(): Range for unknown skill requested, returning builtin value"..r.." "..skill)
						return r
					elseif SkillInfo[skill][info][1]~= nil then
						return SkillInfo[skill][info][1]
					else
						return 0
					end
				end
			else
				logappend("AAI_ERROR","GetSkillInfo(): No skill info type "..info.." found for this skill "..FormatSkill(skill,level).." called by ")
				if info==2 then
					logappend("AAI_ERROR","GetSkillInfo(): Range for unknown skill requested, returning builtin value"..GetV(V_SKILLATTACKRANGE,MyID,skill))
					return GetV(V_SKILLATTACKRANGE,MyID,skill)
				elseif info==7 then
					return 1
				else
					return 0
				end
			end
		else
			logappend("AAI_ERROR","GetSkillInfo(): No skill info found for this skill "..FormatSkill(skill,level).." info type requested "..info)
			if info==2 then
				logappend("AAI_ERROR","GetSkillInfo(): Range for unknown skill requested, returning builtin value"..GetV(V_SKILLATTACKRANGE,MyID,skill))
				return GetV(V_SKILLATTACKRANGE,MyID,skill)
			elseif info==7 then
				return 1
			else
				return 0
			end
		end
	else
		if skill==nil then
			skill="nil"
		end
		if level==nil then
			level="nil"
		end
		if info==nil then
			info="nil"
		end
		logappend("AAI_ERROR","GetSkillInfo(): Invalid arguments - skill="..skill.." level="..level.." info="..info)
		return 0
	end
end
--#######################
--### Other Functions ###
--#######################

function KiteOK(myid)
	local mertype=GetV(V_MERTYPE,myid)
	if (mertype==nil) then
		local homuntype=GetHomunBaseType(myid)
		if ((homuntype==VANILMIRTH or homuntype==FILIR) and DoNotChase==1) then
			return 1
		else
			return 0
		end
	elseif (mertype < 11) then
		return 1
	else
		return 0
	end
end

function DoSkill(skill,level,target,mode,targx,targy)
	if skill==0 or level==0 or skill==nil or level==nil then
		logappend("AAI_ERROR","doskill called skill:"..tostring(skill).."level:"..tostring(level).."target"..tostring(target).."mode"..tostring(mode).."state "..MyState.."pstate "..MyPState)
		return 0
	end
	-- Never request a level the server will refuse (each refusal is a "Skill failed" message)
	level = GetCastableSkillLevel(skill, level)
	if level <= 0 then
		logappend("AAI_SKILLFAIL", "DoSkill: "..FormatSkill(skill,1).." not learned, skipped")
		if AutoSkillCooldown[skill] ~= nil then
			AutoSkillCooldown[skill] = GetTick() + 60000
		end
		return 0
	end
	-- the server needs MORE SP than the cost for homunculus/mercenary skills (rAthena
	-- skill_check_condition_mercenary: sp <= cost fails); at exactly the cost the request
	-- would only produce "Skill failed" until the next SP regen tick
	if GetV(V_SP,MyID) <= GetSkillInfo(skill,3,level) then
		if TraceAIEnabled ~= 0 then TraceAI("DoSkill: "..FormatSkill(skill,level).." skipped, SP not above cost") end
		return 0
	end
	-- Eligibility queries must not spend a level-up probe. Consume it only when a cast is
	-- actually requested, after the SP check, so low SP or range checks cannot lose recovery.
	local learned = SkillLevelProbing ~= 0 and LearnedSkill[skill]
	if learned and learned.cap ~= nil and level > learned.cap then
		learned.probeUp = false
		learned.recheckAt = os.time() + LEARNED_SKILL_RECHECK_SECONDS
		SaveLearnedSkillCap(skill, learned.cap)
		logappend("AAI_SKILLFAIL", "Trying "..FormatSkill(skill, level).." in case it was levelled up")
	end
	if TraceAIEnabled ~= 0 then TraceAI("doskill called skill:"..skill.."level:"..level.."target"..tostring(target)) end
	-- SP before the request, so the skill watcher can spot the cost even if SP regen lands in between
	local spBeforeCast = GetV(V_SP,MyID)
	local targetmode=GetSkillInfo(skill,7)
	if skill==HFLI_SBR44 and AllowSBR44~=1 then
		logappend("AAI_ERROR","Attempt to use SBR 44 blocked. If you really want to use this, set AllowSBR44 = 1")
	elseif targetmode==0 then
		SkillObject(MyID,level,skill,MyID)
	elseif targetmode==1 then
		SkillObject(MyID,level,skill,target)
	elseif targetmode==2 then
		if targx == nil then
			local x,y=GetV(V_POSITION,target)
			SkillGround(MyID,level,skill,x,y)
		else
			SkillGround(MyID,level,skill,targx,targy)
		end
	end
	if mode~=nil and mode > 0 then
		CastSkillMode=mode
		CastSkill=skill
		CastSkillLevel=level
		CastSkillTime=GetTick()
		CastSkillState=0
		CastSkillSP=spBeforeCast
		logappend("AAI_SKILLFAIL", "Mode set "..mode.." skill "..skill.." level "..level)
	else
		if mode~=nil then --mode is negative, call the plugin mode handler.
			DoSkillHandleMode(skill,level,target,mode,targx,targy)
			logappend("AAI_SKILLFAIL", "Mode set "..mode.." skill "..skill.." level "..level)
		end
		-- Attack skills: watch them too (mode 0) so refused levels can be detected, unless a
		-- buff cast is already being watched.
		if CastSkill==0 then
			CastSkillMode=0
			CastSkill=skill
			CastSkillLevel=level
			CastSkillTime=GetTick()
			CastSkillState=0
			CastSkillSP=spBeforeCast
		end
	end
	CastSkillEnemy = MyEnemy
	local t=GetTick();
	local delay=AutoSkillDelay + GetSkillInfo(skill,4,level)+GetSkillInfo(skill,5,level)*CastTimeRatio
	AutoSkillCastTimeout=delay+t
	if AutoSkillCooldown[skill]~=nil then
		local reuse = GetSkillInfo(skill,9,level)
		-- the server allows a single active ground unit of these (ActiveInstance: 1): a new cast
		-- is refused until the previous one has expired
		-- Summon Legion refuses (harness) or wastes the cast (server) while its bugs are alive
		if skill==MH_LAVA_SLIDE or skill==MH_POISON_MIST or skill==MH_SUMMON_LEGION then
			reuse = math.max(reuse, GetSkillInfo(skill,8,level))
		end
		AutoSkillCooldown[skill]=t+reuse+delay
		-- cooldowns survive map changes on the server; save them so the reloaded AI
		-- doesn't recast early and get "Skill failed"
		if GetSkillInfo(skill,9,level) > 0 then
			UpdateTimeoutFile()
		end
	elseif (skill==MH_VOLCANIC_ASH) then --handle the three ash timeouts
		-- a slot is busy until that ash disappears ([8]), not just until the reuse delay ends
		local ashBusy = math.max(GetSkillInfo(skill,8,level), GetSkillInfo(skill,9,level)) + delay
		if (AshTimeout[1] < t) then
			AshTimeout[1]=t+ashBusy
		elseif (AshTimeout[2] < t) then
			AshTimeout[2]=t+ashBusy
		else 
			AshTimeout[3]=t+ashBusy
		end
	end
	delay = delay + GetSkillInfo(skill,6,level)
	AutoSkillTimeout=t+delay
	if AutoSkillCooldown[skill]~=nil then
		if TraceAIEnabled ~= 0 then TraceAI("DoSkill: "..skill.." level:"..level.." target:"..target.." mode:"..targetmode.." delay "..delay.." cooldown: "..AutoSkillCooldown[skill]-GetTick()) end
	else
		if TraceAIEnabled ~= 0 then TraceAI("DoSkill: "..skill.." level:"..level.." target:"..target.." mode:"..targetmode.." delay "..delay) end
	end
	-- spheres the server takes for this skill (SkillSphereCost only exists in the homunculus AI)
	local sphereCost = SkillSphereCost and SkillSphereCost[skill]
	if sphereCost ~= nil then
		MySpheres = math.max(0,MySpheres - sphereCost)
	end
	-- the official server refuses a combo follow-up sent while the previous skill is still playing
	ComboFollowAt=GetTick()+(EleanorComboGap or 0)
	if skill==MH_MIDNIGHT_FRENZY then
		ComboSVTimeout=0
		UpdateTimeoutFile()
	elseif skill==MH_SILVERVEIN_RUSH then
		ComboSVTimeout=GetTick()+2000
		ComboSCTimeout=0
		UpdateTimeoutFile()
	elseif skill==MH_SONIC_CRAW then
		ComboSCTimeout=GetTick()+2000
		ComboSVTimeout=0
	elseif skill==MH_TINDER_BREAKER then
		ComboSCTimeout=GetTick()+2000
		ComboSVTimeout=0
	elseif skill==MH_CBC then
		ComboSVTimeout=GetTick()+2000
		ComboSCTimeout=0
	elseif skill==MH_EQC then
		ComboSVTimeout=0
		ComboSCTimeout=0
	elseif skill==MH_BLAZING_AND_FURIOUS then
		-- the server uses up every sphere after counting the hits
		MySpheres=0
		ComboSCTimeout=0
		ComboSVTimeout=0
		UpdateTimeoutFile()
	elseif skill==MH_THE_ONE_FIGHTER_RISES then
		MySpheres = math.min(10,MySpheres + 1)
		ComboSCTimeout=0
		ComboSVTimeout=0
		UpdateTimeoutFile()
	else --Combo wasn't used, so kill the timeouts
		ComboSCTimeout=0
		ComboSVTimeout=0
	end

	if TraceAIEnabled ~= 0 then TraceAI("DoSkill: "..skill.." level:"..level.." target:"..target.." mode:"..targetmode.." delay "..delay) end
	logappend("AAI_SKILLFAIL", "DoSkill: "..skill.." level:"..level.." target:"..target.." mode:"..targetmode.." delay "..delay)
	-- the level actually requested (may be lower than asked, see GetCastableSkillLevel)
	return level
end

function modtwroSend()
	if modtwROSkillGroundID~=0 then
		logappend("AAI_Lag","Calling skillground function")
		OldSkillGround(MyID,modtwROSkillGroundLV,modtwROSkillGroundID,modtwROSkillGroundX,modtwROSkillGroundY)
		LagReductionCD=LagReduction
	elseif modtwROSkillObjectID~=0 then
		logappend("AAI_Lag","Calling SkillObject function")
		OldSkillObject(MyID,modtwROSkillObjectLV,modtwROSkillObjectID,modtwROSkillObjectTarg)
		LagReductionCD=LagReduction
	else
		if modtwRODidMove==0 then
			if modtwROMoveX~=0 then
				logappend("AAI_Lag","Calling Move function, didmove=0")
				OldMove(MyID,modtwROMoveX,modtwROMoveY)
				LagReductionCD=LagReduction
				modtwRODidMove=1
				modtwRODidAttack=0
			end
		else
			modtwRODidMove=0
		end
		if modtwRODidAttack==0 then
			if modtwROAttackTarget~=0 then
				logappend("AAI_Lag","Calling attack function, didattack=0")
				OldAttack(MyID,modtwROAttackTarget)
				LagReductionCD=LagReduction
				modtwRODidAttack=1
			end
		else
			modtwRODidAttack=0
		end
	end
	modtwROSkillGroundLV,modtwROSkillGroundID,modtwROSkillGroundX,modtwROSkillGroundY,modtwROSkillObjectLV,modtwROSkillObjectID,modtwROSkillObjectTarg,modtwROAttackTarget=0,0,0,0,0,0,0,0
	modtwROAttackTarget,modtwROMoveX,modtwROMoveY=0,0,0
end








-- I SHOULDNT HAVE TO CODE THIS!
function modulo(a,b)
	return a-math.floor(a/b)*b
end
-- OR THIS!
function len(listin)
	local length=0
	for k,v in pairs(listin) do
		length = length + 1
	end
	return length
end

function absceil(x)
	if x>0 then
		return math.ceil(x)
	else
		return math.floor(x)
	end
end

function absunit(x)
	if x==0 then
		return 0
	elseif x > 0 then
		return 1
	else -- x < 0
		return -1
	end
end


-- Logging functions:

function 	FormatSkill(skill,level)
	if skill==nil then
		return "nil skill"
	end
	local output
	local name
	if SkillInfo[skill]==nil then
		name=skill
	elseif SkillInfo[skill][1]==nil then
		name=skill
	else
		name=SkillInfo[skill][1]
	end
	output = name.." ("..skill..")"
	if level == nil then
		return output
	else 
		return output.." level "..level
	end
end

function FormatMotion(motion)
	if motion==0 then
		return "Standing ("..motion..")"
	elseif motion==1 then
		return "Moving ("..motion..")"
	elseif motion==2 or motion==9 then 
		return "Attacking ("..motion..")"
	elseif motion==3 then 
		return "Dead ("..motion..")"
	elseif motion==4 then 
		return "Flinching  ("..motion..")"
	elseif motion==5 then
		return "Bending over ("..motion..")"
	elseif motion==6 then
		return "Sitting ("..motion..")"
	elseif motion==7 then 
		return "Using skill ("..motion..")"
	elseif motion==8 then
		return "Casting ("..motion..")"
	else
		return motion
	end
end

function formatval (val)
	if val == nil then
		return "nil"
	elseif type(val)=="string" then
		return "'"..val.."'"
	elseif type(val)=="function" then
		return "function"
	end
	return val
end

function logappend (filename,message)
	if LogEnable[filename]==1 then
		if TraceAIEnabled ~= 0 then TraceAI("Logging "..filename.." - "..message) end
		outfile = io.open("./"..filename..".log", "a")
		outfile:seek("end")
		if filename=="AAI_SKILLFAIL" then
			outfile:write(os.date("%c").." ("..GetTick()..") "..TypeString..MyState.."\t"..message.."\n")
		else
			outfile:write(os.date("%c").." "..TypeString..MyState.."\t"..message.."\n")
		end
		outfile:close()
	end
end

function formatmypos(steps)
	if steps>10 then
		logappend("AAI_ERROR","Invalid number of steps called for formatmypos() "..steps)
		steps=10
	elseif steps <1 then
		logappend("AAI_ERROR","Invalid number of steps called for formatmypos() "..steps)
		steps=1
	end
	local outstring=""
	for v=1,steps,1 do
		outstring=outstring.."("..MyPosX[v]..","..MyPosY[v]..")"
		if v~=steps then
			outstring=outstring..","
		end
	end
	return outstring
end

function formatpos(x,y)
	return x..","..y
end
--------------------------------------------
-- List utility
--------------------------------------------
List = {}

function List.new ()
	return { first = 0, last = -1}
end

function List.pushleft (list, value)
	local first = list.first-1
	list.first  = first
	list[first] = value;
end

function List.pushright (list, value)
	local last = list.last + 1
	list.last = last
	list[last] = value
end

function List.popleft (list)
	local first = list.first
	if first > list.last then 
		return nil
	end
	local value = list[first]
	list[first] = nil         -- to allow garbage collection
	list.first = first+1
	return value
end

function List.popright (list)
	local last = list.last
	if list.first > last then
		return nil
	end
	local value = list[last]
	list[last] = nil
	list.last = last-1
	return value 
end

function List.clear (list)
	for i,v in ipairs(list) do
		list[i] = nil
	end
--[[
	if List.size(list) == 0 then
		return
	end
	local first = list.first
	local last  = list.last
	for i=first, last do
		list[i] = nil
	end
--]]
	list.first = 0
	list.last = -1
end

function List.size (list)
	local size = list.last - list.first + 1
	return size
end

---
-- Gets the actual learned level of a given skill for a homunculus or mercenary.
-- This is the definitive, corrected version that uses the modern V_SKILLATTACKRANGE_LEVEL
-- constant, correctly handles Homunculus S types checking old skills, and correctly
-- interprets the API's return value of 1 for "not learned".
--
-- @param myid (number): The ID of the homunculus or mercenary.
-- @param skillID (number): The constant for the skill to check (e.g., HFLI_MOON).
-- @return (number): The learned level of the skill (1-10), 0 if not learned, nil if unknown
--         (no skill list for this unit).
-- @return (boolean): true if the level is certain. The client reports range 1 both for
--         "not learned" and for levels whose real range is 1, so for those skills the
--         first value is only an upper bound.
---
-- Diagnostic: logs what the client answers to the range probes for every skill of this unit
-- (enable with LogEnable["AAI_PROBE"]=1), to find a reliable "is it learned" test per client.
ProbeDumped = nil
function DumpSkillProbe(myid)
    if ProbeDumped or LogEnable == nil or LogEnable["AAI_PROBE"] ~= 1 or IsHomun(myid) ~= 1 then
        return
    end
    ProbeDumped = 1
    for _, typ in ipairs({LIF, AMISTR, FILIR, VANILMIRTH, MyHomunType}) do
        for skill, maxLevel in pairs(SkillList[typ] or {}) do
            local row = ""
            for level = 1, maxLevel do
                row = row .. " " .. tostring(GetV(V_SKILLATTACKRANGE_LEVEL, myid, skill, level))
            end
            logappend("AAI_PROBE", "type " .. tostring(typ) .. " skill " .. skill .. " nolevel=" .. tostring(GetV(V_SKILLATTACKRANGE, myid, skill)) .. " perlevel:" .. row)
        end
    end
end

-- On the official client the range probe answers: the table range (or +2 for range-1 melee skills)
-- for learned skills, but table range + 1 for skills that are not learned (Xeno Slasher 8 instead
-- of 7, Silent Breeze 6/8/10 instead of 5/7/9), or a flat 8 where the table range is off (The One
-- Fighter Rises). A plain 1 stays ambiguous (Flitting, Moonlight... report 1 when learned).
local function validSkillProbeAnswer(r, skill, level)
	if type(r) ~= "number" or r < 0 or r >= math.huge or r ~= math.floor(r) then return false end
	-- Self-targeted buffs legitimately have range zero (Stein Wand, Magma Flow...).
	return r > 0 or (SkillInfo[skill] ~= nil and GetSkillInfo(skill, 2, level) == 0)
end

function ProbeAnswerPlausible(skillID, level, r)
    if not validSkillProbeAnswer(r, skillID, level) then return false end
    if r == 1 or not SkillProbeUntrusted() then
        return true
    end
    local expected = SkillInfo[skillID] ~= nil and GetSkillInfo(skillID, 2, level) or nil
    if expected ~= nil and expected > 1 and r == expected + 1 then
        return false
    end
    if r == 8 and (expected == nil or (expected ~= 8 and expected + 2 ~= 8)) then
        return false
    end
    return true
end

function GetLearnedSkillLevel(myid, skillID)
    local maxLevel = 0
    DumpSkillProbe(myid)
    
    if IsHomun(myid) == 1 then
        -- For homunculi, we need to determine which type to use for the lookup.
        local htype = MyHomunType
        local typeForLookup = htype -- Default to the current type (EIRA, BAYERI, etc.)

        -- Check if the skill belongs to one of the original four homunculi.
        if SkillList[LIF][skillID] or SkillList[AMISTR][skillID] or SkillList[FILIR][skillID] or SkillList[VANILMIRTH][skillID] then
        -- Old skill: resolve the base type (Lif/Amistr/Filir/Vanilmirth) for any homunculus.
        typeForLookup = GetHomunBaseType(myid)
        end
        
        -- Now, get the max possible level for this skill from the correct table entry.
        if SkillList[typeForLookup] == nil then
            return nil, false
        end
        maxLevel = SkillList[typeForLookup][skillID] or 0
    else
        local mtype = GetMerType(myid)
        if not (SkillListM and SkillListM[mtype]) then
            return nil, false
        end
        maxLevel = SkillListM[mtype][skillID] or 0
    end

    -- If the skill doesn't exist for this unit type, it can't be learned.
    if maxLevel == 0 then
        return 0, true, 0
    end

    -- Loop downwards from the max level to find the actual learned level.
    local ambiguous = 0
    local filler = false
    local invalid = false
    for level = maxLevel, 1, -1 do
        -- It returns 1 if the skill is NOT known at this level.
        local r = GetV(V_SKILLATTACKRANGE_LEVEL, myid, skillID, level)
        if not validSkillProbeAnswer(r, skillID, level) then invalid = true end
        if r ~= 1 and ProbeAnswerPlausible(skillID, level, r) then
            return level, true, maxLevel
        end
        if r ~= 1 then
            filler = true
        end
        -- Levels whose real range is 1 (e.g. Blast Forge, Toxin Lv1-4) also return 1 when learned.
        -- The highest such level is an upper bound; lower levels must still be probed.
        if ambiguous == 0 and SkillInfo[skillID] ~= nil and GetSkillInfo(skillID, 2, level) == 1 then
            ambiguous = level
        end
    end

    -- A missing/malformed API answer is not proof that a skill is absent, even on private
    -- clients. Try the catalog maximum and let actual cast results refine this uncertain cap.
    if invalid then
        return maxLevel, false, maxLevel, true
    end
    if ambiguous > 0 and not filler then
        return ambiguous, false, maxLevel
    end
    return 0, true, maxLevel, filler
end

-- What the AI knows about the learned level of each skill, used by DoSkill() so it never asks the
-- server for a level the homunculus doesn't have (each refusal shows "Skill failed" in the client).
--   cap      highest level we may request (0 = not learned)
--   upper    upper bound from the client probe
--   exact    cap came from an unambiguous probe (cap == upper)
--   ok       highest level seen succeeding this session (never step below it)
--   rejects  consecutive refused casts at the current cap
--   probeUp  may try cap+1 once (the skill may have been levelled since it was saved)
--   recheckAt wall-clock deadline for the next bounded level-up attempt, also during a session
-- Skills whose level can't be probed (range 1) are saved per owner in data/H_<owner>Skills.lua as
-- {cap, os.time() of the last check}, so the stepping down isn't repeated on every map change and
-- the level-up try happens at most once per LEARNED_SKILL_RECHECK_SECONDS.
LearnedSkill = {}
LearnedSkillSaved = nil
SKILL_REJECTS_TO_STEP_DOWN = 2
LEARNED_SKILL_RECHECK_SECONDS = 3600

function LearnedSkillFile()
	return ConfigPath.."data/H_"..OwnerID.."Skills.lua"
end

local function loadLearnedSkills()
	if LearnedSkillSaved == nil then
		LearnedSkillSaved = {}
		pcall(dofile, LearnedSkillFile())
	end
	if type(LearnedSkillSaved) ~= "table" then LearnedSkillSaved = {} end
end

local function validSavedSkillCap(saved)
	return type(saved) == "table" and type(saved[1]) == "number" and saved[1] >= 0
		and saved[1] < math.huge and saved[1] == math.floor(saved[1])
end

local function savedSkillTime(saved)
	local stamp = tonumber(saved[2])
	if stamp == nil or stamp ~= stamp or stamp < 0 or stamp >= math.huge then return 0 end
	return stamp
end

function SaveLearnedSkills()
	loadLearnedSkills()
	local OutFile = io.open(LearnedSkillFile(), "w")
	if OutFile == nil then
		logappend("AAI_ERROR", "Failed to save learned skill levels for owner "..OwnerID)
		return
	end
	for skill, saved in pairs(LearnedSkillSaved) do
		-- Ignore malformed legacy entries rather than crashing the next otherwise valid save.
		if type(skill) == "number" and skill > 0 and skill < math.huge
			and skill == math.floor(skill) and validSavedSkillCap(saved) then
			OutFile:write("LearnedSkillSaved["..skill.."]={"..saved[1]..","..savedSkillTime(saved).."}\n")
		end
	end
	OutFile:close()
end

function SaveLearnedSkillCap(skill, cap)
	loadLearnedSkills()
	LearnedSkillSaved[skill] = { cap, os.time() }
	SaveLearnedSkills()
end

function SetLearnedSkillCap(skill, info, cap)
	info.cap = cap
	info.rejects = 0
	if not info.exact then
		info.recheckAt = os.time() + LEARNED_SKILL_RECHECK_SECONDS
		SaveLearnedSkillCap(skill, cap)
	end
end

-- TrustSkillProbe: 1 = trust, 0 = distrust, -1 (default) = distrust on the official server only
function SkillProbeUntrusted()
	if TrustSkillProbe == 0 then return true end
	if TrustSkillProbe == 1 then return false end
	return ServerType ~= SERVER_PRIVATE
end

-- Highest level of `skill` in this unit's catalog (nil when the unit has no catalog for it).
function GetSkillMaxLevel(skill)
	if IsHomun(MyID) == 1 then
		local typeForLookup = MyHomunType
		if SkillList[LIF][skill] or SkillList[AMISTR][skill] or SkillList[FILIR][skill] or SkillList[VANILMIRTH][skill] then
			typeForLookup = GetHomunBaseType(MyID)
		end
		if SkillList[typeForLookup] == nil then return nil end
		return SkillList[typeForLookup][skill] or 0
	end
	local mtype = GetMerType(MyID)
	if not (SkillListM and SkillListM[mtype]) then return nil end
	return SkillListM[mtype][skill] or 0
end

function GetSkillLevelCap(skill)
	-- SkillLevelProbing = 0: do not ask the client at all; the configured level is used as-is
	-- (capped to the catalog), so nothing steps down or up behind the player's back.
	if SkillLevelProbing == 0 then
		return GetSkillMaxLevel(skill)
	end
	local info = LearnedSkill[skill]
	if info == nil then
		local cap, exact, maxLevel, filler = nil, false, 0, false
		if IsHomun(MyID) == 1 then
			cap, exact, maxLevel, filler = GetLearnedSkillLevel(MyID, skill)
		end
		-- Official clients answer the range probe in their own way: the table range when the skill
		-- is learned, and the "not learned" filler (range + 1, or a flat 8) when it is not - but
		-- the filler also shows up for learned skills whose range the client reports differently
		-- from SkillInfo (Lava Slide on LATAM answered 8 for every level and the option was
		-- disabled at startup). Without a trustworthy probe, "not learned" proves nothing: an
		-- enabled skill is tried at the configured maximum, and SkillCastResult lowers the level
		-- when the server keeps refusing it. Only a skill missing from the unit's catalog
		-- (maxLevel 0) is 0 here.
		local unproven = false
		if cap ~= nil and SkillProbeUntrusted() and cap == 0 and maxLevel > 0 then
			cap = maxLevel
			exact = false
			unproven = true
		end
		info = { cap = cap, upper = cap, exact = exact, ok = 0, rejects = 0, probeUp = false,
			unproven = unproven }
		LearnedSkill[skill] = info
		if cap ~= nil and not exact then
			loadLearnedSkills()
			local saved = LearnedSkillSaved[skill]
			if validSavedSkillCap(saved) and saved[1] < cap then
				info.cap = saved[1]
				-- A future timestamp (clock corrected backwards) must not postpone retries for days.
				local stamp = savedSkillTime(saved)
				info.recheckAt = math.min(stamp, os.time()) + LEARNED_SKILL_RECHECK_SECONDS
			end
		end
		if cap ~= nil then
			logappend("AAI_SKILLFAIL", "Learned level of "..FormatSkill(skill, info.cap).." upper "..cap
				.." exact="..tostring(exact)..(filler and " filler" or "")..(unproven and " unproven" or ""))
		end
	end
	if not info.exact and info.cap ~= nil and info.upper ~= nil and info.cap < info.upper
		and info.recheckAt ~= nil then
		local now = os.time()
		info.recheckAt = math.min(info.recheckAt, now + LEARNED_SKILL_RECHECK_SECONDS)
		if now >= info.recheckAt then info.probeUp = true end
	end
	return info.cap
end

-- Level DoSkill() should actually request (0 = don't cast).
function GetCastableSkillLevel(skill, level)
	local cap = GetSkillLevelCap(skill)
	if cap == nil or level <= cap then
		return level
	end
	if SkillLevelProbing == 0 then return cap end
	local info = LearnedSkill[skill]
	if info.probeUp and cap < info.upper then
		return cap + 1
	end
	return cap
end

-- Called by the skill watcher once it knows whether a cast went through.
function SkillCastResult(skill, level, success)
	if SkillLevelProbing == 0 then
		return
	end
	local info = LearnedSkill[skill]
	if info == nil or info.cap == nil then
		return
	end
	if success then
		info.rejects = 0
		if level > info.ok then
			info.ok = level
		end
		if level > info.cap then
			SetLearnedSkillCap(skill, info, level)
			info.probeUp = true
		end
		return
	end
	-- A refused level-up probe just confirms the saved level. Probed levels are trusted; failures
	-- there are range/interrupt problems, not the level.
	-- With a distrusted probe (official client) there is no trusted probe value at all: the server
	-- is the only source of truth. While the skill has never worked, a refusal may simply mean the
	-- requested level is above the learned one, so it steps down one level at a time. After the
	-- first success the level is proven; a later refusal is a range, interruption or "already
	-- active" problem and is left to the CastInterrupt backoff.
	if SkillProbeUntrusted() and (info.exact or info.ok > 0) then
		return
	end
	if level > info.cap or info.exact or level ~= info.cap or level <= info.ok then
		return
	end
	-- Without enough SP the server refuses any level: that says nothing about the learned one
	local cost = GetSkillInfo(skill, 3, level)
	if cost ~= nil and GetV(V_SP, MyID) <= cost then
		logappend("AAI_SKILLFAIL", FormatSkill(skill, level).." failed with SP below its cost ("..GetV(V_SP, MyID).."/"..cost.."): level kept")
		return
	end
	info.rejects = info.rejects + 1
	if info.rejects >= SKILL_REJECTS_TO_STEP_DOWN then
		if TraceAIEnabled ~= 0 then TraceAI("Server keeps refusing "..FormatSkill(skill, level)..", lowering to level "..(level - 1)) end
		logappend("AAI_SKILLFAIL", "Server keeps refusing "..FormatSkill(skill, level)..", lowering to level "..(level - 1))
		SetLearnedSkillCap(skill, info, level - 1)
		if info.cap > 0 and AutoSkillCooldown[skill] ~= nil then
			AutoSkillCooldown[skill] = 1
		end
	end
end

---
-- Base type (LIF, AMISTR, FILIR, VANILMIRTH) of a regular homunculus, indexed by V_HOMUNTYPE.
-- IDs 1-16 repeat the four base types in order; anything else (0, Homunculus S) is absent.
---
HomunBaseOfId = {}
for id = 1, 16 do
    HomunBaseOfId[id] = (id - 1) - math.floor((id - 1) / 4) * 4 + 1
end

local HomunProbeOrder = {
    { HFLI_FLEET, FILIR, "Filir" },
    { HVAN_CAPRICE, VANILMIRTH, "Vanilmirth" },
    { HAMI_DEFENCE, AMISTR, "Amistr" },
    { HLIF_HEAL, LIF, "Lif" },
}

local function ConfiguredHomunBase()
    if OldHomunType ~= nil and OldHomunType >= LIF and OldHomunType <= VANILMIRTH then
        return OldHomunType
    end
    return 0
end

---
-- Probes the skills a Homunculus S inherited from its base homunculus.
-- Only a successful detection is cached in DetectedOldHomunType. While nothing is detected
-- (e.g. no inherited skill learned yet) the configured OldHomunType is used as a failsafe
-- and the probe is retried every few seconds, so learning a skill later is picked up.
-- @return (number): LIF, AMISTR, FILIR or VANILMIRTH; 0 when unknown.
---
function GetDetectedHomunType(myid)
    if DetectedOldHomunType ~= nil then
        return DetectedOldHomunType
    end
    local now = GetTick()
    if now < NextHomunTypeProbe then
        return ConfiguredHomunBase()
    end

    -- V_SKILLATTACKRANGE returns 1 for skills that are not learned. Skills with range 0 or
    -- a range above 1 are used so a learned skill can't be mistaken for an unlearned one.
    for _, probe in ipairs(HomunProbeOrder) do
        local learned = GetV(V_SKILLATTACKRANGE, myid, probe[1]) ~= 1
        -- Some clients answer 1 to the level-less query even for learned skills; the per-level
        -- query (as in GetLearnedSkillLevel) is the reliable one there.
        if not learned then
            for skill, maxLevel in pairs(SkillList[probe[2]]) do
                for level = maxLevel, 1, -1 do
                    local r = GetV(V_SKILLATTACKRANGE_LEVEL, myid, skill, level)
                    if r ~= 1 and ProbeAnswerPlausible(skill, level, r) then
                        learned = true
                        break
                    end
                end
                if learned then
                    break
                end
            end
        end
        if learned then
            DetectedOldHomunType = probe[2]
            if TraceAIEnabled ~= 0 then TraceAI("Homunculus base type auto-detected as: " .. probe[3]) end
            logappend("AAI_SKILLFAIL", "Homunculus base type detected as " .. probe[3])
            return DetectedOldHomunType
        end
    end
    logappend("AAI_SKILLFAIL", "Homunculus base type not detected, using OldHomunType " .. tostring(OldHomunType))

    NextHomunTypeProbe = now + 5000
    if TraceAIEnabled ~= 0 then TraceAI("Base type not detected yet. Using configured OldHomunType as failsafe.") end
    return ConfiguredHomunBase()
end

---
-- Base type of the current homunculus, for any regular homunculus or Homunculus S.
-- Unknown types return 0, which matches no base type (so no inherited skill is assumed).
-- @return (number): LIF, AMISTR, FILIR or VANILMIRTH; 0 when unknown.
---
function GetHomunBaseType(myid)
    local base = HomunBaseOfId[MyHomunType]
    if base ~= nil then
        return base
    end
    if MyHomunType ~= nil and MyHomunType >= 17 then
        return GetDetectedHomunType(myid)
    end
    return 0
end

HomunBaseNames = { [LIF] = "Lif", [AMISTR] = "Amistr", [FILIR] = "Filir", [VANILMIRTH] = "Vanilmirth" }
HomunSNames = { [EIRA] = "Eira", [BAYERI] = "Bayeri", [SERA] = "Sera", [DIETER] = "Dieter", [ELEANOR] = "Eleanor" }

---
-- Name used by the per-type preset file (Types/<Name>.lua): the base name for a regular
-- homunculus, the Homunculus S name otherwise. nil for an unknown type.
---
function GetHomunTypeName()
    local base = HomunBaseOfId[MyHomunType]
    if base ~= nil then
        return HomunBaseNames[base]
    end
    return HomunSNames[MyHomunType]
end

---
-- Applies Types/<Name>.lua on top of H_Config.lua. The file only lists the options that
-- differ for this homunculus type; a missing file means the global config is used as is.
-- @return (string): a line for the startup log, or "" when nothing was applied.
---
function ApplyTypeConfig(myid)
    if IsHomun(myid) ~= 1 then
        return ""
    end
    local name = GetHomunTypeName()
    if name == nil then
        return ""
    end
    local path = ConfigPath .. "Types/" .. name .. ".lua"
    local f = io.open(path, "r")
    if f == nil then
        return ""
    end
    f:close()
    local ok, err = pcall(dofile, path)
    if not ok then
        logappend("AAI_ERROR", "Type config " .. path .. " failed: " .. tostring(err))
        return "\nType config " .. name .. ".lua has an error and was not fully applied: " .. tostring(err)
    end
    TypeConfigApplied = name
    return "\nType config applied: " .. name .. ".lua"
end

---
-- Checks and corrects user configuration at startup. This is the definitive version.
-- 1. Disables all skill options not relevant to the current homunculus type.
-- 2. For relevant skills, it uses GetLearnedSkillLevel to find the actual learned level.
-- 3. If the user's configured level is higher than the learned level, it adjusts it down.
-- 4. If a skill is not learned at all (level 0), it disables the 'Use' option for it.
--
-- @param myid (number): The ID of the homunculus.
-- @param logstring (string): The existing log string to append messages to.
-- @return (string): The updated log string with any new messages.
---
function LintSkillOptions(myid, logstring)
    local htype = MyHomunType
    
    -- A master list of all homunculus-specific skill options, grouped by type.
    -- { "Use" option, "Level" option (or nil), skill_constant, friendly_skill_name }
    local allSkillOptions = {
        [EIRA] = {
            { "UseEiraEraseCutter", "EiraEraseCutterLevel", MH_ERASER_CUTTER, "Eraser Cutter" },
            { "UseEiraXenoSlasher", "EiraXenoSlasherLevel", MH_XENO_SLASHER, "Xeno Slasher" },
            { "UseEiraSilentBreeze", "EiraSilentBreezeLevel", MH_SILENT_BREEZE, "Silent Breeze" },
            { "UseEiraOveredBoost", nil, MH_OVERED_BOOST, "Overed Boost" },
            { "UseEiraLightOfRegene", "EiraLightOfRegeneLevel", MH_LIGHT_OF_REGENE, "Light of Regenerate" },
            { "UseEiraTwisterCutter", "EiraTwisterCutterLevel", MH_TWISTER_CUTTER, "Twister Cutter" },
            { "UseEiraAbsoluteZephyr", "EiraAbsoluteZephyrLevel", MH_ABSOLUTE_ZEPHYR, "Absolute Zephyr" }
        },
        [BAYERI] = {
            { "UseBayeriStahlHorn", "BayeriStahlHornLevel", MH_STAHL_HORN, "Stahl Horn" },
            { "UseBayeriHailegeStar", "BayeriHailegeStarLevel", MH_HEILIGE_STANGE, "Heilige Stange" },
            { "UseBayeriAngriffModus", nil, MH_ANGRIFFS_MODUS, "Angriffs Modus" },
            { "UseBayeriGoldenPherze", nil, MH_GOLDENE_FERSE, "Goldene Ferse" },
            { "UseBayeriSteinWand", "BayeriSteinWandLevel", MH_STEINWAND, "Stein Wand" },
            { "UseBayeriGlanzenSpies", "BayeriGlanzenSpiesLevel", MH_GLANZEN_SPIES, "Glanzen Spies" },
            { "UseBayeriHeiligePferd", "BayeriHeiligePferdLevel", MH_HEILIGE_PFERD, "Heilige Pferd" },
            { "UseBayeriGoldeneTone", "BayeriGoldeneToneLevel", MH_GOLDENE_TONE, "Goldene Tone" }
        },
        [SERA] = {
            { "UseSeraParalyze", "SeraParalyzeLevel", MH_NEEDLE_OF_PARALYZE, "Needle of Paralyze" },
            { "UseSeraPoisonMist", "SeraPoisonMistLevel", MH_POISON_MIST, "Poison Mist" },
            { "UseSeraPainkiller", nil, MH_PAIN_KILLER, "Pain Killer" },
            { "UseSeraCallLegion", "SeraCallLegionLevel", MH_SUMMON_LEGION, "Summon Legion" },
            { "UseSeraToxinOfMandara", "SeraToxinOfMandaraLevel", MH_TOXIN_OF_MANDARA, "Toxin of Mandara" },
            { "UseSeraNeedleStinger", "SeraNeedleStingerLevel", MH_NEEDLE_STINGER, "Needle Stinger" }
        },
        [DIETER] = {
            { "UseDieterLavaSlide", "DieterLavaSlideLevel", MH_LAVA_SLIDE, "Lava Slide" },
            { "UseDieterVolcanicAsh", nil, MH_VOLCANIC_ASH, "Volcanic Ash" },
            { "UseDieterMagmaFlow", nil, MH_MAGMA_FLOW, "Magma Flow" },
            { "UseDieterGraniticArmor", nil, MH_GRANITIC_ARMOR, "Granitic Armor" },
            { "UseDieterPyroclastic", "DieterPyroclasticLevel", MH_PYROCLASTIC, "Pyroclastic" },
            { "UseDieterTempering", nil, MH_TEMPERING, "Tempering" },
            { "UseDieterBlastForge", nil, MH_BLAST_FORGE, "Blast Forge" }
        },
        [ELEANOR] = {
            { "UseEleanorSonicClaw", "EleanorSonicClawLevel", MH_SONIC_CRAW, "Sonic Claw" },
            { "UseEleanorBlazingAndFurious", "EleanorBlazingAndFuriousLevel", MH_BLAZING_AND_FURIOUS, "Blazing and Furious" },
            { "UseEleanorTheOneFighterRises", "EleanorTheOneFighterRisesLevel", MH_THE_ONE_FIGHTER_RISES, "The One Fighter Rises" }
        }
    }

    -- Stage 1: Disable all options for homunculus types that we are NOT.
    for homunType, options in pairs(allSkillOptions) do
        if homunType ~= htype then
            for _, optionData in ipairs(options) do
                local useOptionName = optionData[1]
                if _G[useOptionName] ~= nil and _G[useOptionName] ~= 0 then
                    logstring = logstring .. "Disabling irrelevant option: " .. useOptionName .. "\n"
                    _G[useOptionName] = 0
                end
            end
        end
    end

    -- Stage 2 only makes sense with the probe: without it there is no learned level to compare.
    if SkillLevelProbing == 0 then
        return logstring
    end

    -- Stage 2: For our current homunculus type, check skills and adjust levels.
    if allSkillOptions[htype] then
        for _, optionData in ipairs(allSkillOptions[htype]) do
            local useOptionName = optionData[1]
            local levelOptionName = optionData[2]
            local skillConst = optionData[3]
            local skillName  = optionData[4]

            local learnedLevel = GetSkillLevelCap(skillConst)
            local info = LearnedSkill[skillConst]

            if learnedLevel == nil then
                -- No skill list for this unit, nothing to check.
            elseif learnedLevel == 0 then
                -- An uncertain zero is temporary. Keep the user's option enabled so a level-up
                -- retry can reach DoSkill after the deadline, including without reloading the AI.
                if not info.exact then
                    logstring = logstring .. skillName .. ": casts refused every level; paused until the next level retry.\n"
                elseif _G[useOptionName] and _G[useOptionName] ~= 0 then
                    logstring = logstring .. "Disabled " .. useOptionName .. " - skill ("..skillName..") not learned"
                        .. (info.exact and ".\n" or " (the server refused every level).\n")
                    _G[useOptionName] = 0
                end
            else
                -- Check if the configured level is too high (if a level option exists). For skills whose
                -- level can't be probed keep the upper bound, so DoSkill() can still try one level up.
                if levelOptionName and _G[levelOptionName] and _G[levelOptionName] > info.upper then
                    logstring = logstring .. "Adjusting " .. levelOptionName .. " from " .. _G[levelOptionName] .. " to learned level " .. info.upper .. ".\n"
                    _G[levelOptionName] = info.upper
                end
                if info.unproven and _G[useOptionName] and _G[useOptionName] ~= 0 then
                    logstring = logstring .. skillName .. ": this client cannot report the learned level; using level "
                        .. learnedLevel .. " (at most " .. info.upper .. "), lowered if the server refuses it.\n"
                elseif not info.exact then
                    logstring = logstring .. skillName .. ": learned level can't be read exactly (range 1); using level " .. learnedLevel .. " (at most " .. info.upper .. "), adjusted if the server refuses it.\n"
                end
            end
        end
    end

    return logstring
end

-- New Functions
function GetSOwner2ndBuffSkill(myid)
	local htype
	local level = 0
	local skill = 0
	local skillopt = 0
	if (IsHomun(myid)==1) then
		htype=MyHomunType
		if	htype==DIETER and UseDieterTempering~=0 then
			skill = MH_TEMPERING
			level = SkillList[htype][skill]
			skillopt = UseDieterTempering
		elseif htype==EIRA and UseEiraLightOfRegene~=nil and UseEiraLightOfRegene~=0 then
			skill = MH_LIGHT_OF_REGENE
			skillopt = UseEiraLightOfRegene
			level = math.min(EiraLightOfRegeneLevel or 5, SkillList[htype][skill] or 0)
			if level > 0 and (GetV(V_MOTION,OwnerID)==MOTION_DEAD or HPPercent(OwnerID) > (EiraLightOfRegeneOwnerHP or 100)) then
				-- level 0 with a valid skill means "not now"; returning 0,0,0 would disable the buff for good
				return skill,0,skillopt
			end
		end
	end
	if level==0 then
		return 0,0,0
	end
	return skill,level,skillopt
end

-- Returns the first enabled, off-cooldown skill from {enabled, skill, configuredLevel} entries
function PickReadySkill(htype,candidates)
	for i,c in ipairs(candidates) do
		if c[1]~=nil and c[1]~=0 and c[2]~=nil and IsSkillReady(c[2]) then
			local level=c[3] or SkillList[htype][c[2]] or 0
			if level~=0 then
				return c[2],level
			end
		end
	end
	return 0,0
end

-- Bayeri: Heilige Stange/Pferd ignore DEF but only beat Stahl Horn on a pair of monsters when their
-- DEF is high (homun_bench.py: break-even near DEF 110); 3+ always win. Glanzen Spies vs Stahl Horn is
-- left to SkillPickScore (SkillDamage), which reproduces the benchmark's break-even.
BAYERI_PAIR_MIN_DEF = 110
BAYERI_PACK_SKILL_FULL_COUNT = 3
-- Eleanor: The One Fighter Rises ignores DEF while her Sonic Claw combos do not. On a lone target it
-- breaks even near DEF 210 and wins from there (homun_bench.py: +3% at DEF 250, +21% at DEF 500,
-- +51% at DEF 1000, -17% at DEF 0).
ELEANOR_LONE_TOFR_MIN_DEF = 220
-- With a pack her Sonic Claw chains only keep SP under the AoE's price: skipping them is +19..32%
ELEANOR_PACK_NO_SONIC_COUNT = 3
-- Blazing And Furious hits once per sphere for about 1/7 of The One Fighter Rises per hit and costs the
-- same SP, so it only pays with a lot of spheres (the minimum is set by homun_bench.py)
ELEANOR_BLAZING_MIN_SPHERES = 6
function EleanorLoneTofrWorthIt(skill, count, target)
	if MyHomunType ~= ELEANOR or skill ~= MH_THE_ONE_FIGHTER_RISES or count < 1 then
		return false
	end
	local info = GetMobInfo(target)
	return info ~= nil and info[7] ~= nil and info[7] >= ELEANOR_LONE_TOFR_MIN_DEF
end

-- True when Sonic Claw should not start a chain because the pack is better served by The One Fighter Rises
function EleanorPackSkipsSonicClaw(target)
	if MyHomunType ~= ELEANOR or UseEleanorTheOneFighterRises ~= 1 then
		return false
	end
	local lv = GetCastableSkillLevel(MH_THE_ONE_FIGHTER_RISES, EleanorTheOneFighterRisesLevel or 10)
	if lv <= 0 then
		return false
	end
	local mobmode = 0
	if AutoMobMode == 2 then
		mobmode = 1
	end
	return GetMobCount(MH_THE_ONE_FIGHTER_RISES, lv, target, mobmode) >= ELEANOR_PACK_NO_SONIC_COUNT
end

function GetNewSAtkSkill(myid)
	if IsHomun(myid)~=1 then
		return 0,0
	end
	local htype=MyHomunType
	if htype==EIRA then
		return PickReadySkill(htype,{{UseEiraTwisterCutter,MH_TWISTER_CUTTER,EiraTwisterCutterLevel}})
	elseif htype==BAYERI then
		return PickReadySkill(htype,{{UseBayeriGlanzenSpies,MH_GLANZEN_SPIES,BayeriGlanzenSpiesLevel}})
	elseif htype==SERA then
		return PickReadySkill(htype,{{UseSeraNeedleStinger,MH_NEEDLE_STINGER,SeraNeedleStingerLevel}})
	end
	return 0,0
end

function GetNewMobSkill(myid,target,tact_skillclass)
	if IsHomun(myid)~=1 then
		return 0,0
	end
	local htype=MyHomunType
	if htype==EIRA then
		return PickReadySkill(htype,{{UseEiraAbsoluteZephyr,MH_ABSOLUTE_ZEPHYR,EiraAbsoluteZephyrLevel}})
	elseif htype==SERA then
		return PickReadySkill(htype,{{UseSeraToxinOfMandara,MH_TOXIN_OF_MANDARA,SeraToxinOfMandaraLevel}})
	elseif htype==BAYERI then
		return PickReadySkill(htype,{{UseBayeriHeiligePferd,MH_HEILIGE_PFERD,BayeriHeiligePferdLevel}})
	elseif htype==DIETER then
		return PickReadySkill(htype,{{UseDieterBlastForge,MH_BLAST_FORGE,nil}})
	elseif htype==ELEANOR then
		local candidates = {
			{UseEleanorTheOneFighterRises,MH_THE_ONE_FIGHTER_RISES,EleanorTheOneFighterRisesLevel},
			{UseEleanorBlazingAndFurious,MH_BLAZING_AND_FURIOUS,EleanorBlazingAndFuriousLevel}
		}
		for _, candidate in ipairs(candidates) do
			local skill = candidate[2]
			if candidate[1] ~= nil and candidate[1] ~= 0 and IsSkillReady(skill)
				and not IsOffensiveCastPaused(skill)
				and not (skill == MH_BLAZING_AND_FURIOUS and (MySpheres or 0) < ELEANOR_BLAZING_MIN_SPHERES) then
				local level = candidate[3] or SkillList[htype][skill] or 0
				if level ~= 0 and (target == nil or ShouldUseMobSkill(skill, level, target, tact_skillclass)) then
					return skill, level
				end
			end
		end
	end
	return 0,0
end
