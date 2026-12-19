-----------------------------
-- Dr. Azzy's Merc/Homun AI
-- Written by Dr. Azzy of iRO Chaos
-- This AI is intended for use on official servers only
-- Permission granted to distribute in unmodified form.
-- You may expand the AI freely through the M_Extra and H_Extra files
MainVersion="2.2"

-- AI_main is loaded after H_Config/M_Config, so ServerType is final here
ApplyServerType()

local nextEleanorSphereAttack = 0
local eleanorPreferredStylePending = false

function GetEleanorPreferredStyle()
	if UseEleanorSonicClaw == 1 then return FIGHTING_MODE end
	if UseEleanorTinderBreaker == 1 and (AutoComboMode ~= 0 or Berserk_ComboAlways == 1) then
		return GRAPPLING_MODE
	end
	if UseEleanorBlazingAndFurious == 1 or UseEleanorTheOneFighterRises == 1 then
		return FIGHTING_MODE
	end
	return nil
end

function ResetEleanorAfterDeath()
	MySpheres = 0
	ComboSCTimeout, ComboSVTimeout, ComboFollowAt = 0, 0, 0
	CastSkill, CastSkillLevel, CastSkillMode, CastSkillState, CastSkillTime = 0, 0, 0, 0, 0
	MySkill, MySkillLevel = 0, 0
	MyEnemy, CommandedEnemy = 0, 0
	MyState = IDLE_ST
	MyAttackStanceX, MyAttackStanceY = 0, 0
	EleanorModeResyncPending, EleanorModeResyncSkill, EleanorModeResyncEnemy = 0, 0, 0
	EleanorModeResyncTick = 0
	AutoSkillCastTimeout, AutoSkillTimeout = 0, 0
	nextEleanorSphereAttack = 0
end

function HandleEleanorLifeState()
	if MyHomunType ~= ELEANOR then return false end
	local dead = GetV(V_HP, MyID) <= 0 or GetV(V_MOTION, MyID) == MOTION_DEAD
	if dead then
		if EleanorWasDead ~= 1 then
			ResetEleanorAfterDeath()
			EleanorWasDead = 1
			logappend("AAI_SKILLFAIL", "Eleanor died; cleared pending casts, combos and sphere estimate")
			UpdateTimeoutFile()
		end
		return true
	end
	if EleanorWasDead == 1 then
		ResetEleanorAfterDeath()
		EleanorWasDead = 0
		-- Resurrection starts in fighting style on rAthena; later starter confirmation can resync.
		EleanorMode = FIGHTING_MODE
		EleanorModeChangedTick, EleanorLastHitTick = GetTick(), GetTick()
		MyLastSP = GetV(V_SP, MyID)
		MyStart = GetTick()
		eleanorPreferredStylePending = true
		logappend("AAI_SKILLFAIL", "Eleanor revived; rebuilding spheres and applying configured preferred style")
		UpdateTimeoutFile()
	end
	return false
end

function ApplyEleanorPreferredStyle()
	if not eleanorPreferredStylePending or MyHomunType ~= ELEANOR then return false end
	local preferred = GetEleanorPreferredStyle()
	if preferred == nil or EleanorDoNotSwitchMode == 1 or EleanorMode == preferred then
		eleanorPreferredStylePending = false
		return false
	end
	if CastSkill ~= 0 or GetTick() < AutoSkillCastTimeout then return true end
	if GetCastableSkillLevel(MH_STYLE_CHANGE, 1) <= 0
		or GetV(V_SP, MyID) <= GetSkillInfo(MH_STYLE_CHANGE, 3, 1) then return false end
	eleanorPreferredStylePending = false
	logappend("AAI_SKILLFAIL", "Eleanor applying configured preferred style "..preferred)
	return DoSkill(MH_STYLE_CHANGE, 1, MyID, 8) ~= 0
end

-- A refused starter is ambiguous; probe the other style without changing the tracked mode.
ELEANOR_RESYNC_RETRY_MS = 5000
-- Grappling style only gains spheres from hits taken: without spheres for Tinder Breaker and no hit
-- for this long, go back to fighting style to build them by attacking
ELEANOR_GRAPPLE_NO_HIT_MS = 5000

function TryEleanorModeResync(skill)
	if MyHomunType ~= ELEANOR then
		return false
	end
	if EleanorModeResyncPending == 1 and skill == EleanorModeResyncSkill then
		EleanorModeResyncPending = 0
		return false
	end
	if EleanorModeResyncTick > 0 and GetTick() < EleanorModeResyncTick + ELEANOR_RESYNC_RETRY_MS then
		return false
	end
	local probeSkill
	if skill == MH_SONIC_CRAW and EleanorMode == FIGHTING_MODE then
		probeSkill = MH_TINDER_BREAKER
	elseif skill == MH_TINDER_BREAKER and EleanorMode == GRAPPLING_MODE then
		probeSkill = MH_SONIC_CRAW
	end
	if probeSkill == nil or CastSkillEnemy == nil or CastSkillEnemy == 0
		or (probeSkill == MH_SONIC_CRAW and UseEleanorSonicClaw ~= 1)
		or (probeSkill == MH_TINDER_BREAKER and UseEleanorTinderBreaker ~= 1) then
		return false
	end
	EleanorModeResyncPending = 1
	EleanorModeResyncTick = GetTick()
	EleanorModeResyncSkill = probeSkill
	EleanorModeResyncEnemy = CastSkillEnemy
	logappend("AAI_SKILLFAIL", "Eleanor starter refused; keeping style "..EleanorMode.." until "..FormatSkill(probeSkill, 1).." confirms another style")
	return true
end

function GetEleanorStyleProbe()
	if MyHomunType ~= ELEANOR or EleanorModeResyncPending ~= 1 then return 0, 0 end
	if MyEnemy == 0 or MyEnemy ~= EleanorModeResyncEnemy
		or GetTick() >= EleanorModeResyncTick + ELEANOR_RESYNC_RETRY_MS
		or GetV(V_MOTION, MyEnemy) == MOTION_DEAD then
		EleanorModeResyncPending = 0
		return 0, 0
	end
	local skill = EleanorModeResyncSkill
	local enabled = skill == MH_SONIC_CRAW and UseEleanorSonicClaw or UseEleanorTinderBreaker
	local wanted = skill == MH_SONIC_CRAW and EleanorSonicClawLevel or EleanorTinderBreakerLevel
	local level = GetCastableSkillLevel(skill, wanted or 5)
	if enabled ~= 1 or level <= 0 or MySpheres < math.max(SkillSphereCost[skill] or 0, AutoComboSpheres)
		or not IsSkillReady(skill) then return 0, 0 end
	return skill, level
end

-- True when Eleanor sits in grappling style unable to start Tinder Breaker and nothing hits her
-- (the owner tanks), so she would never get the spheres back
function EleanorShouldLeaveGrappling(availsp)
	if MyHomunType ~= ELEANOR or EleanorMode ~= GRAPPLING_MODE or EleanorDoNotSwitchMode == 1
		or UseEleanorSonicClaw ~= 1 or CastSkill ~= 0 then
		return false
	end
	local now = GetTick()
	if MySpheres >= math.max(1, AutoComboSpheres or 1) or ComboSCTimeout > now or ComboSVTimeout > now then
		return false
	end
	if now < math.max(EleanorLastHitTick, EleanorModeChangedTick) + ELEANOR_GRAPPLE_NO_HIT_MS then
		return false
	end
	return availsp - ReserveSP >= GetSkillInfo(MH_STYLE_CHANGE, 3, 1)
end

local function IsVanilCapriceForS(skill)
    return skill == HVAN_CAPRICE and MyHomunType >= 17 and UseVanilCaprice ~= 0
end

ResCmdList			= List.new()
-- As of dev 15, global variables are now in Const_.lua
AutoSkillCooldown		= {}
AutoSkillCooldown[HFLI_MOON]=0
AutoSkillCooldown[HVAN_CAPRICE]=0
AutoSkillCooldown[HVAN_SELFDESTRUCT]=0
AutoSkillCooldown[HVAN_CHAOTIC]=0
AutoSkillCooldown[HLIF_HEAL]=0
AutoSkillCooldown[MH_POISON_MIST]=0
AutoSkillCooldown[MH_LAVA_SLIDE]=0
AutoSkillCooldown[MH_STEINWAND]=0 	
AutoSkillCooldown[MH_SUMMON_LEGION]=0
AutoSkillCooldown[HAMI_CASTLE]=0
-- Old homunculus buffs: the reuse delay can outlast the buff (rAthena Bulwark Lv5: 20 s buff,
-- 30 s cooldown), so recasting when the buff drops only produced "Skill failed".
for _,cdskill in pairs({HLIF_AVOID,HLIF_CHANGE,HAMI_DEFENCE,HAMI_BLOODLUST,HFLI_FLEET,HFLI_SPEED}) do
	AutoSkillCooldown[cdskill]=0
end
-- Homun S attack skills: track reuse delay so the AI doesn't spam casts that the server rejects.
-- The Eleanor chain follow-ups (CBC/EQC) are left out on purpose; their chain is timed by
-- ComboSCTimeout/ComboSVTimeout. Tinder Breaker is tracked: with no after-cast delay on the private
-- server the next chain would start inside the 500 ms reuse window and be refused.
-- Sonic Claw starts the chain but is also cast on its own, so its cooldown is tracked.
for _,cdskill in pairs({MH_ERASER_CUTTER,MH_XENO_SLASHER,MH_STAHL_HORN,MH_HEILIGE_STANGE,MH_NEEDLE_OF_PARALYZE,
	MH_TWISTER_CUTTER,MH_ABSOLUTE_ZEPHYR,MH_GLANZEN_SPIES,MH_HEILIGE_PFERD,MH_NEEDLE_STINGER,
	MH_TOXIN_OF_MANDARA,MH_BLAZING_AND_FURIOUS,MH_THE_ONE_FIGHTER_RISES,MH_BLAST_FORGE,
	MH_TINDER_BREAKER,MH_SONIC_CRAW,MH_SILENT_BREEZE,MH_GOLDENE_TONE,MH_PAIN_KILLER}) do
	AutoSkillCooldown[cdskill]=0
end
-----------Config checking----------------

function GetStartupLogPath()
	return TypeString=="M" and "AAIStartM.txt" or "AAIStartH.txt"
end

function doInit(myid)
	local logstring="Checking config..."
	-- 1.x configs spelled the mercenary berserk options with a z (Berzerk_*). They never worked;
	-- accept both so an existing M_Config.lua starts behaving instead of silently doing nothing.
	local legacy = {
		{ "UseBerserkMobbed", UseBerserkMobbed, UseBerzerkMobbed },
		{ "UseBerserkSkill", UseBerserkSkill, UseBerzerkSkill },
		{ "UseBerserkAttack", UseBerserkAttack, UseBerzerkAttack },
		{ "Berserk_SkillAlways", Berserk_SkillAlways, Berzerk_SkillAlways },
		{ "Berserk_Dance", Berserk_Dance, Berzerk_Dance },
		{ "Berserk_IgnoreMinSP", Berserk_IgnoreMinSP, Berzerk_IgnoreMinSP },
	}
	for _, e in ipairs(legacy) do
		if e[2] == nil and e[3] ~= nil then
			_G[e[1]] = e[3]
			logstring = logstring .. "\n" .. e[1] .. " read from the legacy Berzerk_* name"
		end
	end
	logstring=logstring..ApplyTypeConfig(myid)
	if IsHomun(myid) == 0 then -- if the stupid devs made GetV(V_MERTYPE,id) work i wouldnt need this!
		MercType=GetMerType(myid)
		logstring=logstring.."\n"..GetMercenaryStartupDiagnostics(myid)
	end
	if (UseAttackSkill==0 and UseSkillOnly==1) then
		UseSkillOnly = 0
		logstring=logstring.."\nUseAttackSkill==0, but UseSkillOnly==1. This will break the AI. UseSkillOnly set to 0. "
	end
	if DanceMinSP < 0 then
		DanceMinSP=math.floor(GetV(V_MAXSP,MyID)*DanceMinSP/100)*-1
	end
	if ChaseSPPauseSP < 0 then
		ChaseSPPauseSP=math.floor(GetV(V_MAXSP,MyID)*ChaseSPPauseSP/100)*-1
	end
	MyMaxSP=GetV(V_MAXSP,MyID)
	MyLastSP=GetV(V_SP,MyID)
	local loadtimesuccess = pcall(loadtimeouts)
	if loadtimesuccess==false then
		logstring=logstring.."\nfailed to load timeouts for owner "..OwnerID.." if this is the first time you've used this account with AzzyAI, disregard this message"
	end
	GetDetectedHomunType(myid)
	if LintUserOptions ~= 0 then
		logstring = LintSkillOptions(myid, logstring)
	end
	local OutFile=io.open(GetStartupLogPath(),"a")
	if OutFile == nil then
		error("No write permissions for RO folder, please fix permissions on the RO folder in order to use AzzyAI.\n"..logstring)
	else
		OutFile:write(logstring)
		OutFile:close()
	end
	local mskill,mlevel=GetMobSkill(MyID)
	if mskill==0 and ((MyHomunType==SERA and PoisonMistMode~=0) or (MyHomunType==DIETER and LavaSlideMode~=0)) then
		mskill,mlevel=GetSightOrAoE(MyID)
	end
	if mskill~=0 and mlevel~=0 and AoEReserveSP==1 and AutoMobMode~=0 then
		ReserveSP=GetSkillInfo(mskill,3,mlevel)
	end
	OnInit()
	if AggressiveRelogTracking~=1 then
		MagTimeout=MagTimeout+500
		SOffensiveTimeout=SOffensiveTimeout+500
		SDefensiveTimeout=SDefensiveTimeout+500
		SOwnerBuffTimeout=SOwnerBuffTimeout+500
		SOwner2ndBuffTimeout=SOwner2ndBuffTimeout+500
		GuardTimeout=GuardTimeout+500
		QuickenTimeout=QuickenTimeout+500
		OffensiveOwnerTimeout	= OffensiveOwnerTimeout+500
		DefensiveOwnerTimeout	= DefensiveOwnerTimeout+500
		OtherOwnerTimeout		= OtherOwnerTimeout+500
	else
		timelag=LastAITime_ART-GetTick()
		MagTimeout=MagTimeout+timelag
		SOffensiveTimeout=SOffensiveTimeout+timelag
		SDefensiveTimeout=SDefensiveTimeout+timelag
		SOwnerBuffTimeout=SOwnerBuffTimeout+timelag
		SOwner2ndBuffTimeout=SOwner2ndBuffTimeout+timelag
		GuardTimeout=GuardTimeout+timelag
		QuickenTimeout=QuickenTimeout+timelag
		OffensiveOwnerTimeout	= OffensiveOwnerTimeout+timelag
		DefensiveOwnerTimeout	= DefensiveOwnerTimeout+timelag
		OtherOwnerTimeout		= OtherOwnerTimeout+timelag
	end
	AdjustCapriceLevel()
	UpdateTimeoutFile()
	DoneInit=1
	eleanorPreferredStylePending = MyHomunType == ELEANOR
end
function AdjustCapriceLevel()
	local msp=GetV(V_MAXSP,MyID)
	if msp < 30 and VanCapriceLevel==nil then 
		if msp >=28 then
			VanCapriceLevel=4
		elseif msp >=26 then
			VanCapriceLevel=3
		elseif msp >=24 then
			VanCapriceLevel=2
		else
			VanCapriceLevel=1
		end
	end
end
function loadtimeouts()
	if IsHomun(MyID)==1 then
		dofile(ConfigPath.."data/H_"..OwnerID.."Timeouts.lua")
	else
		dofile(ConfigPath.."data/M_"..OwnerID.."Timeouts.lua")
	end
	-- GetTick() restarts with Windows; a saved cooldown further away than any reuse delay is stale
	local tick=GetTick()
	for skill,cooldown in pairs(AutoSkillCooldown) do
		if cooldown > tick + 600000 then
			AutoSkillCooldown[skill]=0
		end
	end
	local maxDuration=0
	for _,info in pairs(SkillInfo) do
		if type(info[8])=="table" then
			for _,duration in pairs(info[8]) do
				if type(duration)=="number" and duration > maxDuration then
					maxDuration=duration
				end
			end
		elseif type(info[8])=="number" and info[8] > maxDuration then
			maxDuration=info[8]
		end
	end
	local latestValid=tick+maxDuration+60000
	local timeoutNames={"MagTimeout","SOffensiveTimeout","SDefensiveTimeout","SOwnerBuffTimeout","SOwner2ndBuffTimeout","GuardTimeout","QuickenTimeout","OffensiveOwnerTimeout","DefensiveOwnerTimeout","OtherOwnerTimeout"}
	for _,name in ipairs(timeoutNames) do
		local timeout=_G[name]
		if AggressiveRelogTracking~=1 and type(timeout)=="number" and timeout > latestValid then
			logappend("AAI_SKILLFAIL","Discarding stale saved timer "..name.."="..timeout.." at tick "..tick)
			_G[name]=0
		end
	end
	if AggressiveRelogTracking==1 then
		if IsHomun(MyID)==1 then
			dofile(AggressiveRelogPath.."H_"..OwnerID.."Time.lua")
		else
			dofile(AggressiveRelogPath.."M_"..OwnerID.."Time.lua")
		end
	end
end

--########################################
--### Friend the merc/homun - old one  ###
--### by Misch, new one by Dr. Azzy    ###
--########################################

if (AssumeHomun==1) then
	if (NewAutoFriend==0) then
		local Hactors = GetActors()
		-- the client may not expose any actor before the first AI() call
		if Hactors ~= nil and Hactors[1] ~= nil then
			local Howner = GetV(V_OWNER,Hactors[1])
			local FX, FY = 0, 0
			local OX,OY = GetV(V_POSITION,Howner)
			for i,v in ipairs(Hactors) do
				if (v ~= Howner) then
					if (IsMonster(v)==0) then
						FX,FY = GetV(V_POSITION,v)
						if (FX==OX and FY==OY and v<100000) then --is not a player
							MyFriends[v]=2
						end
					end
				end
			end
		end
	else
		NeedToDoAutoFriend=1
		if TraceAIEnabled ~= 0 then TraceAI("Setting NeedToDoAutoFriend") end
	end
end
--####################################
--######## Command Processing ########
--####################################

function	OnMOVE_CMD (x,y)
	if TraceAIEnabled ~= 0 then TraceAI ("OnMOVE_CMD") end
	if GetDistanceAPR(OwnerID,x,y) > 15 or x==0 or y==0 then -- Bogus move command
		local ox,oy=GetV(V_POSITION,OwnerID)
		logappend("AAI_ERROR","move command to invalid location "..formatpos(x,y).." owner pos "..formatpos(ox,oy))
		if TraceAIEnabled ~= 0 then TraceAI("OnMOVE_CMD - Command disregarded; invalid location logged") end
		return
	end
	
	ResetCounters()
	if ( x == MyDestX and y == MyDestY and MOTION_MOVE == GetV(V_MOTION,MyID)) then
		return
	end

	--local curX, curY = GetV (V_POSITION,MyID)
	--if (math.abs(x-curX)+math.abs(y-curY) > 15) then
	--	List.pushleft (ResCmdList,{MOVE_CMD,x,y})
	--	x = math.floor((x+curX)/2)  
	--	y = math.floor((y+curY)/2)
	--end
	MyMoveX,MyMoveY=x,y
	MyDestX,MyDestY=x,y
	Move (MyID,MyDestX,MyDestY)	
	MyState = MOVE_CMD_ST
	if (MirAIFriending==1) then --emulate MirAI's annoying friending process
		if TraceAIEnabled ~= 0 then TraceAI("Starting Friend Routine") end
		local actors = GetActors()
		for i,v in ipairs(actors) do
			if (IsMonster(v)~=1 and v~=OwnerID and v~=MyID) then
				xx,yy=GetV(V_POSITION,v)
				if (xx==x and (yy+1==y or yy-1==y)) then
					
					if (MyFriends[v]==nil) then
						MyFriends[v] = 1
						UpdateFriends()
						MyState=FRIEND_CIRCLE_ST
						if TraceAIEnabled ~= 0 then TraceAI("Friend Addition") end
						NewFriendX,NewFriendY=GetV(V_POSITION,v)
						return
					elseif (MyFriends[v]~=nil) then
						MyFriends[v] = nil
						UpdateFriends()
						MyState=FRIEND_CROSS_ST
						if TraceAIEnabled ~= 0 then TraceAI("Friend Removal") end
						NewFriendX,NewFriendY=GetV(V_POSITION,v)
						return
					end
				end
			end
		end
	end
end


function	OnSTOP_CMD ()

	if TraceAIEnabled ~= 0 then TraceAI ("OnSTOP_CMD") end
	logappend("AAI_ERROR","STOP_CMD sent! This should NEVER HAPPEN!")
	if (GetV(V_MOTION,MyID) ~= MOTION_STAND) then
		Move (MyID,GetV(V_POSITION,MyID))
	end
	MyState = IDLE_ST
	MyDestX = 0
	MyDestY = 0
	MyEnemy = 0
	EnemyPosX = {0,0,0,0,0,0,0,0,0,0}
	EnemyPosY = {0,0,0,0,0,0,0,0,0,0}
	MySkill = 0

end


function	OnATTACK_OBJECT_CMD (id)
	if TraceAIEnabled ~= 0 then TraceAI ("OnATTACK_OBJECT_CMD") end
	ResetCounters()
	MySkill = 0
	MyEnemy = id
	CommandedEnemy = id
	BypassKSProtect=1
	if (UseBerserkAttack==1) then
		BerserkMode=1
	end
	MyState = CHASE_ST
	OnCHASE_ST()
end


function	OnATTACK_AREA_CMD (x,y)

	if TraceAIEnabled ~= 0 then TraceAI ("OnATTACK_AREA_CMD") end
	logappend("AAI_ERROR","ATTACK_AREA_CMD sent! This should NEVER HAPPEN!")
	if (x ~= MyDestX or y ~= MyDestY or MOTION_MOVE ~= GetV(V_MOTION,MyID)) then
		Move (MyID,x,y)	
	end
	MyDestX = x
	MyDestY = y
	MyEnemy = 0
	EnemyPosX = {0,0,0,0,0,0,0,0,0,0}
	EnemyPosY = {0,0,0,0,0,0,0,0,0,0}
	MyState = ATTACK_AREA_CMD_ST
	
end

function	OnPATROL_CMD (x,y)

	if TraceAIEnabled ~= 0 then TraceAI ("OnPATROL_CMD") end
	logappend("AAI_ERROR","PATROL_CMD sent! This should NEVER HAPPEN!")
	MyPatrolX , MyPatrolY = GetV (V_POSITION,MyID)
	MyDestX = x
	MyDestY = y
	Move (MyID,x,y)
	MyState = PATROL_CMD_ST

end


function	OnHOLD_CMD ()

	if TraceAIEnabled ~= 0 then TraceAI ("OnHOLD_CMD") end
	logappend("AAI_ERROR","HOLD_CMD sent! This should NEVER HAPPEN!")
	MyDestX = 0
	MyDestY = 0
	MyEnemy = 0
	EnemyPosX = {0,0,0,0,0,0,0,0,0,0}
	EnemyPosY = {0,0,0,0,0,0,0,0,0,0}
	MyState = HOLD_CMD_ST

end


function	OnSKILL_OBJECT_CMD (level,skill,id)

	if TraceAIEnabled ~= 0 then TraceAI ("OnSKILL_OBJECT_CMD"..skill.." "..id.." "..level) end
	ResetCounters()
	if skill==MH_PAIN_KILLER and IsPlayer(id)==1 and PainkillerFriends~=0 and id~=OwnerID then
		MyPState = MyState
		MyState = PROVOKE_ST
		MyPEnemy = id
		MyPSkill = skill
		MyPSkillLevel = level
		MyPMode = id
		if MyFriends[id]~=FRIEND then
			MyFriends[id]=PKFRIEND
			if PainkillerFriendsSave==1 then
				UpdateFriends()
			end
		end
		return OnPROVOKE_ST()
	else
		MySkillLevel = level
		MySkill = skill
		MyEnemy = id
		if IsMonster(id)==1 and SuperPassive~=1 then
			BypassKSProtect=1
			if (UseBerserkSkill==1) then
				BerserkMode=1
			end
			MyState = CHASE_ST
			OnCHASE_ST()
		else
			MyState = SKILL_OBJECT_CMD_ST
		end
	end
end


function	OnSKILL_AREA_CMD (level,skill,x,y)
	ResetCounters()
	if TraceAIEnabled ~= 0 then TraceAI ("OnSKILL_AREA_CMD") end
	targetx,targety=Closest(MyID,x,y,AttackRange(MyID,skill,level))
	Move (MyID,targetx,targety)
	MyDestX = x
	MyDestY = y
	MySkillLevel = level
	MySkill = skill
	MyState = SKILL_AREA_CMD_ST
	
end

function	OnFOLLOW_CMD ()
	ReturnToMoveHold = 0 
	if (MyState ~= FOLLOW_CMD_ST) then
		if StickyStandby > 0 then
			ShouldStandby=1
		end
		BetterMoveToOwner (MyID,FollowStayBack)
		MyState = FOLLOW_CMD_ST
		MyEnemy = 0 
		EnemyPosX = {0,0,0,0,0,0,0,0,0,0}
		EnemyPosY = {0,0,0,0,0,0,0,0,0,0}
		MySkill = 0
		if TraceAIEnabled ~= 0 then TraceAI ("OnFOLLOW_CMD") end
	else
		if StickyStandby > 0 then
			ShouldStandby=0
		end
		MyState = IDLE_ST
		MyEnemy = 0 
		EnemyPosX = {0,0,0,0,0,0,0,0,0,0}
		EnemyPosY = {0,0,0,0,0,0,0,0,0,0}
		MySkill = 0
		if TraceAIEnabled ~= 0 then TraceAI ("FOLLOW_CMD_ST --> IDLE_ST") end
	end

end




function	ProcessCommand (msg)

	if	(msg[1] == MOVE_CMD) then
		if TraceAIEnabled ~= 0 then TraceAI ("MOVE_CMD") end
		OnMOVE_CMD (msg[2],msg[3])
	elseif	(msg[1] == STOP_CMD) then
		if TraceAIEnabled ~= 0 then TraceAI ("STOP_CMD") end
		OnSTOP_CMD ()
	elseif	(msg[1] == ATTACK_OBJECT_CMD) then
		if TraceAIEnabled ~= 0 then TraceAI ("ATTACK_OBJECT_CMD") end
		OnATTACK_OBJECT_CMD (msg[2])
	elseif	(msg[1] == ATTACK_AREA_CMD) then
		if TraceAIEnabled ~= 0 then TraceAI ("ATTACK_AREA_CMD") end
		OnATTACK_AREA_CMD (msg[2],msg[3])
	elseif	(msg[1] == PATROL_CMD) then
		if TraceAIEnabled ~= 0 then TraceAI ("PATROL_CMD") end
		OnPATROL_CMD (msg[2],msg[3])
	elseif	(msg[1] == HOLD_CMD) then
		if TraceAIEnabled ~= 0 then TraceAI ("HOLD_CMD") end
		OnHOLD_CMD ()
	elseif	(msg[1] == SKILL_OBJECT_CMD) then
		if TraceAIEnabled ~= 0 then TraceAI ("SKILL_OBJECT_CMD") end
		OnSKILL_OBJECT_CMD (msg[2],msg[3],msg[4],msg[5])
	elseif	(msg[1] == SKILL_AREA_CMD) then
		if TraceAIEnabled ~= 0 then TraceAI ("SKILL_AREA_CMD") end
		OnSKILL_AREA_CMD (msg[2],msg[3],msg[4],msg[5])
	elseif	(msg[1] == FOLLOW_CMD) then
		if TraceAIEnabled ~= 0 then TraceAI ("FOLLOW_CMD") end
		OnFOLLOW_CMD ()
	end
end

function ResetCounters()
	MyPState				= 0
	MyPSkill				= 0
	MyPEnemy				= 0
	MyPSkillLevel			= 0
	MySkillUsedCount		= 0
	ChaseGiveUpCount		= 0
	AttackGiveUpCount		= 0
	ChaseDebuffUsed			= 0
	AttackDebuffUsed		= 0
	BypassKSProtect			= 0
	BerserkMode				= 0
	ReturnToState			= 0
	NewFriend				= 0
	FriendMotionTime		= 0
	FriendCircleIter		= 0
	FriendCircleTimeout		= 0
	SkillObjectCMDTimeout	= 0
	FollowTryCount			= 0
	MyMoveX,MyMoveY			= 0,0
	if CastSkillMode < 0 then
		CastSkill=0
		CastSkillLevel=0
		CastSkillMode=0
	end
	return
end

--###############################
--######## State Process ########
--###############################


function	OnIDLE_ST ()
	-- MoveSticky: the move command pins the homunculus around the cell where it arrived
	-- (ReturnToMoveHold/StickyX,StickyY, set by OnMOVE_CMD_ST) instead of following the owner.
	-- While pinned it does not idle-walk and only engages enemies when MoveStickyFight = 1;
	-- the "Following" block below already measures the distance to that cell, so it walks back
	-- to it after a fight.
	local pinned = (MoveSticky ~= 0 and ReturnToMoveHold ~= 0)
	if TraceAIEnabled ~= 0 then TraceAI ("OnIDLE_ST") end
	ResetCounters()
	MySkill					= 0
	MyDestX					= 0
	MyDestY					= 0
	MyEnemy					= 0
	if (DoIdleTasks()==nil) then
		return
	end
	--StickyStandby handling
	if (ShouldStandby==1 and StickyStandby > 0) then
		MyState=FOLLOW_CMD_ST
		return
	end
	--Targeting
	if SuperPassive~=1 and (not pinned or MoveStickyFight==1) then
		local	object = SelectEnemy(GetFriendTargets())
		if (object ~= 0) then							-- MYOWNER_ATTACKED_IN
			MyState = CHASE_ST
			MyEnemy = object
			if TraceAIEnabled ~= 0 then TraceAI ("IDLE_ST -> CHASE_ST : MYOWNER_ATTACKED_IN") end
			if (FastChangeCount < FastChangeLimit and FastChange_I2C ==1) then
				OnCHASE_ST()
			end
			return 
		end
		local aggro
		if (HPPercent(MyID) > AggroHP and (SPPercent(MyID) > AggroSP or AggroSP==0) and (ShouldStandby == 0 or StickyStandby ==0) ) then
			aggro=1
		else
			aggro=0
		end
		object = SelectEnemy(GetEnemyList(MyID,aggro))
		if object~=0 then
			MyState = CHASE_ST
			MyEnemy = object
			if TraceAIEnabled ~= 0 then TraceAI ("IDLE_ST -> CHASE_ST : ATTACKED_IN") end
			if (FastChangeCount < FastChangeLimit and FastChange_I2C ==1) then
				return OnCHASE_ST()
			end
			return	
		end
		if (aggro==1 and HasTankTargets and TankMonsterCount < TankMonsterLimit) then
			object = SelectEnemy(GetEnemyList(MyID,-1))
			if (object ~= 0) then
				MyState = TANKCHASE_ST
				MyEnemy = object
				if TraceAIEnabled ~= 0 then TraceAI ("IDLE_ST -> TANKCHASE_ST") end
				return
			end
		end
	end
	--Following
	local stayaway = DoStayAway()
	if stayaway == true then
		return
	end
	local distance
	if ReturnToMoveHold ~=0 then
		distance = GetDistanceAP(MyID,StickyX,StickyY)
	else
		distance = GetDistanceFromOwner(MyID)
	end
	if stayaway ~= nil then
		-- keeping the stay-away distance: no following or idle walking
	elseif (UseIdleWalk~=0 and not pinned and HPPercent(MyID) > AggroHP and SPPercent(MyID) > math.max(AggroSP,IdleWalkSP)) then -- CHECK
		if ( distance > GetMoveBounds() or distance == -1) then		-- MYOWNER_OUTSIGNT_IN
			MyState = FOLLOW_ST
			if TraceAIEnabled ~= 0 then TraceAI ("IDLE_ST -> FOLLOW_ST") end
			return
		else 
			if TraceAIEnabled ~= 0 then TraceAI("IDLE_ST -> IDLEWALK_ST, idle walk mode ="..UseIdleWalk) end
			MyState=IDLEWALK_ST
		end
	elseif (( distance > DiagonalDist(FollowStayBack+1) and not (ChaseSPPause==1 and GetV(V_SP,MyID) < ChaseSPPauseSP and GetTick() - math.max(LastMovedTime,LastSPTime) > (5000-ChaseSPPauseTime)))or distance == -1) then		-- MYOWNER_OUTSIGNT_IN
		MyState = FOLLOW_ST
		if TraceAIEnabled ~= 0 then TraceAI ("IDLE_ST -> FOLLOW_ST") end
		return OnFOLLOW_ST()
	end	
	if UseAutoHeal==3 then
		if DoHealingTasks(MyID) == 1 then 
			return
		end
	end
	DoAutoBuffs(-2)
	if UseIdleWalk ~=0 and not pinned and stayaway == nil and HPPercent(MyID) > AggroHP and SPPercent(MyID) > math.max(AggroSP,IdleWalkSP) then
		if TraceAIEnabled ~= 0 then TraceAI("IDLE_ST -> IDLEWALK_ST, idle walk mode ="..UseIdleWalk) end
		MyState=IDLEWALK_ST
	end
end

function	OnFOLLOW_ST ()

	if TraceAIEnabled ~= 0 then TraceAI ("OnFOLLOW_ST - follow try count: "..FollowTryCount.." ownerpos: "..formatpos(GetV(V_POSITION,OwnerID)).."my pos history:"..formatmypos(10)) end
	local dist = GetDistanceFromOwner(MyID)
	if dist > GetMoveBounds() then 
		ReturnToMoveHold = 0
		StickyX,StickyY=0,0
	end
	if ReturnToMoveHold ~=0 then
		dist = GetDistanceAP(MyID,StickyX,StickyY)
	end
	if (dist <= DiagonalDist(FollowStayBack+1)
		or (ReturnToMoveHold == 0 and GetStayAwayDistance() > 0 and GetDistanceAR(MyID,OwnerID) <= GetStayAwayDistance()+1)) then		--  DESTINATION_ARRIVED_IN 
		FollowTryCount=0
		MyState = IDLE_ST
		if TraceAIEnabled ~= 0 then TraceAI ("FOLLOW_ST -> IDLE_ST ownerpos: "..formatpos(GetV(V_POSITION,OwnerID)).."my pos history:"..formatmypos(10)) end
		if (FastChangeCount < FastChangeLimit and FastChange_F2I==1) then
			FastChangeCount = FastChangeCount+1
			return OnIDLE_ST()
		end
	else
		if (FollowTryCount > FollowTryPanic and GetV(V_MOTION,MyID)~=MOTION_MOVE) then
			if FollowTryCount > 2*FollowTryPanic then
				if FollowTryCount > 3*FollowTryPanic then 
					if TraceAIEnabled ~= 0 then TraceAI("FOLLOW_ST -> IDLE_ST - Can't follow even using panic'ed methods - Giving up") end
					MyState=IDLE_ST
					if (FastChangeCount < FastChangeLimit and FastChange_F2I==1) then
						FastChangeCount = FastChangeCount+1
						return OnIDLE_ST()
					end
				else
					if ReturnToMoveHold ==0 then
						MoveToOwner(MyID)
						FollowTryCount=FollowTryCount+1
						if TraceAIEnabled ~= 0 then TraceAI("Emergency follow - MoveToOwner() called") end
					else 
						if TraceAIEnabled ~= 0 then TraceAI("FOLLOW_ST -> IDLE_ST - Can't get to move sticky location even using panic'ed methods - Giving up") end
						MyState=IDLE_ST
						if (FastChangeCount < FastChangeLimit and FastChange_F2I==1) then
							FastChangeCount = FastChangeCount+1
							return OnIDLE_ST()
						end
					end
				end
			else
				FollowTryCount=FollowTryCount+1
				if ReturnToMoveHold==0 then
					BetterMoveToOwner (MyID,1)
				else
					BetterMoveToLoc(MyID,1,StickyX,StickyY)
				end
			end
		else
			local dx,dy
			if ReturnToMoveHold==0 then
				dx,dy=BetterMoveToOwnerXY(MyID,FollowStayBack)
			else
				dx,dy=BetterMoveToLocXY(MyID,FollowStayBack,StickyX,StickyY)
			end
			local mx,my=GetV(V_POSITION,MyID)
			--TraceAI("followobstacle dest"..formatpos(dx,dy).." pos "..formatpos(mx,my))
			if math.abs(my-dy) <=1 then
				--TraceAI("math.abs(my-dy) <=1")
				if math.abs(mx-dx) <=1 then --We could be in a bounce loop, better see if we are
					--TraceAI("math.abs(my-dy) <=1")
					if MyPosY[1]==my then
						for v=2,5,1 do
							if MyPosX[v]==dx then
								MoveToOwner(MyID)
								FollowTryCount=FollowTryCount+1
								if TraceAIEnabled ~= 0 then TraceAI("Bounce loop detected, emergency measures taken") end
								break
							end
							if v==5 then
								MyDestX,MyDestY=dx,dy
								Move(MyID,MyDestX,MyDestY)
							end
						end
					else
						MyDestX,MyDestY=dx,dy
						Move(MyID,MyDestX,MyDestY)
					end
				else
					--TraceAI("math.abs(mx-dx) > 1"..math.abs(mx-dx))
					MyDestX,MyDestY=dx,dy
					Move(MyID,MyDestX,MyDestY)
				end
			else
				--TraceAI("math.abs(my-dy) > 1"..math.abs(my-dy))
				MyDestX,MyDestY=dx,dy
				Move(MyID,MyDestX,MyDestY)
			end
			if (GetV(V_MOTION,MyID) ~= MOTION_MOVE) then
				FollowTryCount=FollowTryCount+1
			else
				FollowTryCount=0
			end
		end
		if TraceAIEnabled ~= 0 then TraceAI ("FOLLOW_ST -> FOLLOW_ST ownerpos: "..formatpos(GetV(V_POSITION,OwnerID)).."my pos history:"..formatmypos(10).."dest cell"..formatpos(MyDestX,MyDestY)) end
		return
	end
end

function OnCHASE_ST()
    -- an explicitly ordered monster (CommandedFightStay) may be chased outside the owner's move
    -- bounds: the owner can be weak and want the homunculus to fight away from him
    local free = (CommandedFightStay == 1 and MyEnemy ~= 0 and MyEnemy == CommandedEnemy) and true or false
    MyAttackStanceX, MyAttackStanceY = 0, 0
    if TraceAIEnabled ~= 0 then TraceAI("OnCHASE_ST") end
    local aggro = GetAggroCount()
    if (aggro > UseBerserkMobbed and UseBerserkMobbed > 0) then
        BerserkMode = 1
    end
    if DoAutoBuffs(-1) == 1 then
        DoAutoBuffs(2)
    end
    local skill, level
    if (UseSkillOnly == 1 and MySkill ~= 0) then
        skill, level = GetAtkSkill(MyID)
    end
    if (IsNotKS(MyID, MyEnemy) == 0) then
        local reason = GetKSReason(MyID, MyEnemy)
        if TraceAIEnabled ~= 0 then TraceAI("CHASE_ST -> IDLE_ST : Enemy is taken "..reason) end
        MyState = IDLE_ST
        MyEnemy = 0
        EnemyPosX = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
        EnemyPosY = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
        MyDestX, MyDestY = 0, 0
        ChaseGiveUpCount = 0
        if (FastChangeCount < FastChangeLimit and FastChange_C2I == 1) then
            FastChangeCount = FastChangeCount + 1
            return OnIDLE_ST()
        end
    end
    if (true == IsOutOfSight(MyID, MyEnemy)) then -- ENEMY_OUTSIGHT_IN
        MyState = IDLE_ST
        MyEnemy = 0
        EnemyPosX = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
        EnemyPosY = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
        MyDestX, MyDestY = 0, 0
        if TraceAIEnabled ~= 0 then TraceAI("CHASE_ST -> IDLE_ST : Enemy out of sight") end
        ChaseGiveUpCount = 0

        if (FastChangeCount < FastChangeLimit and FastChange_C2I == 1) then
            FastChangeCount = FastChangeCount + 1
            return OnIDLE_ST()
        else
            return
        end
    end
    if GetV(V_MOTION, MyID) ~= MOTION_MOVE then
        if ChaseGiveUpCount > ChaseGiveUp then
            Unreachable[MyEnemy] = 1
            if SelectEnemy(GetEnemyList(MyID, -2)) == MyEnemy then --Oh crap,
                if TraceAIEnabled ~= 0 then TraceAI("CHASE_ST -> FOLLOW_ST : Target "..MyEnemy.." marked unreachable but is also rescue target! Trying follow state in hopes of a clean line of attack from owner") end
                MyState = FOLLOW_ST
                MyEnemy = 0
                EnemyPosX = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
                EnemyPosY = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
                MyDestX, MyDestY = 0, 0
                ChaseGiveUpCount = 0
                return OnFOLLOW_ST()
            elseif AllTargetUnreachable == 1 then
                MyState = FOLLOW_ST
                MyDestX, MyDestY = 0, 0
                if TraceAIEnabled ~= 0 then TraceAI("CHASE_ST -> FOLLOW_ST : All targets marked unreachable, and can't reach "..MyEnemy) end
                ChaseGiveUpCount = 0
                MyEnemy = 0
                EnemyPosX = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
                EnemyPosY = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
                return OnFOLLOW_ST()
            else
                MyState = IDLE_ST
                MyDestX, MyDestY = 0, 0
                if TraceAIEnabled ~= 0 then TraceAI("CHASE_ST -> IDLE_ST : Marking target "..MyEnemy.." unreachable") end
                ChaseGiveUpCount = 0
                MyEnemy = 0
                EnemyPosX = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
                EnemyPosY = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
                if (FastChangeCount < FastChangeLimit and FastChange_C2I == 1) then
                    FastChangeCount = FastChangeCount + 1
                    return OnIDLE_ST()
                else
                    return
                end
            end
        end
        ChaseGiveUpCount = ChaseGiveUpCount + 1
    elseif MyEnemies[3] == MyEnemy and GetDistanceAPR(MyEnemy, MyPosX[3], MyPosY[3]) <= GetDistanceAR(MyID, MyEnemy) then
        ChaseGiveUpCount = ChaseGiveUpCount + 1
        if TraceAIEnabled ~= 0 then TraceAI("CHASE_ST: We're not getting any closer - we were "..GetDistanceAPR(MyEnemy, MyPosX[3], MyPosY[3]).." cells away 2 cycles ago, now "..GetDistanceAR(MyID, MyEnemy).." Increment ChaseGiveUpCount") end
    end
    OnChaseStart()
    if OpportunisticTargeting == 1 and MySkill == 0 and SuperPassive ~= 1 and IsRescueTarget(MyEnemy) == 0 then
        if (HPPercent(MyID) > AggroHP and (SPPercent(MyID) > AggroSP or AggroSP == 0) and (ShouldStandby == 0 or StickyStandby == 0)) then
            aggro = 1
        else
            aggro = 0
        end
        local object = SelectEnemy(GetEnemyList(MyID, aggro), MyEnemy)
        if object ~= 0 then
            if TraceAIEnabled ~= 0 then TraceAI("Opportunistic target change - dropping target "..MyEnemy.." for target "..object) end
            MyEnemy = object
            EnemyPosX = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
            EnemyPosY = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
        end
    elseif ((MySkill == MH_TINDER_BREAKER or MySkill == MH_EQC or MySkill == MH_CBC) and EleanorMode == FIGHTING_MODE) or ((MySkill == MH_SONIC_CRAW or MySkill == MH_SILVERVEIN_RUSH or MySkill == MH_MIDNIGHT_FRENZY) and EleanorMode == GRAPPLING_MODE) then
        if EleanorDoNotSwitchMode == 1 then
            if TraceAIEnabled ~= 0 then TraceAI("Was told to use "..FormatSkill(MySkill, MySkillLevel).." but am in wrong mode for it, and EleanorDoNotSwitchMode==1") end
            logappend("AAI_ERROR", "Was told to use "..FormatSkill(MySkill, MySkillLevel).." but am in wrong mode for it, and EleanorDoNotSwitchMode==1")
        else
            if AutoSkillTimeout < GetTick() then
                DoSkill(MH_STYLE_CHANGE, 1, MyID, 8)
            end
        end
    end
    if (true == IsInAttackSight(MyID, MyEnemy, skill, level)) then -- ENEMY_INATTACKSIGHT_IN
        MyState = ATTACK_ST
        AttackTimeout = GetTick() + AttackTimeLimit
        ChaseGiveUpCount = 0
        if TraceAIEnabled ~= 0 then TraceAI("CHASE_ST -> ATTACK_ST : ENEMY_INATTACKSIGHT_IN") end
        if (FastChangeCount < FastChangeLimit and FastChange_C2A == 1) then
            FastChangeCount = FastChangeCount + 1
            return OnATTACK_ST()
        else
            return
        end
    elseif UseSkillOnly == -1 and (GetTick() >= AutoSkillTimeout) then
        local dist = GetDistanceA(MyID, MyEnemy)
        local tact_skill, tact_debuff, tact_sp, tact_skillclass = CapSkillTactic(GetTact(TACT_SKILL, MyEnemy), MyEnemy), GetTact(TACT_DEBUFF, MyEnemy), GetTact(TACT_SP, MyEnemy), GetTact(TACT_SKILLCLASS, MyEnemy)
        local skilltouse = {-1, 0, 0}
        local TargetedSkills = GetTargetedSkills(MyID)
        local availsp = GetV(V_SP, MyID)
        if BerserkMode ~= 1 or Berserk_IgnoreMinSP ~= 1 then
            availsp = availsp - tact_sp
        end
        if TraceAIEnabled ~= 0 then TraceAI("Begin autoskill while chasing routine") end
        local skill_level
        if (tact_skill < 0) then -- Negative value of TACT_SKILL -> 1 cast of skill
            skill_level = tact_skill * -1 -- with level = to the absolute value of the
            tact_skill = 1 -- value of TACT_SKILL.
        else
            skill_level = 11
        end
        for i, v in ipairs(TargetedSkills) do
            local skilltype = v[1]
            if v[2] ~= 0 and SkillElementOKFor(v[2], MyEnemy) then
                if IsInAttackSight(MyID, MyEnemy, v[2], v[3]) == true then
                    if (IsMobSkillType(skilltype) and UseHomunSSkillChase == 1 and AutoMobMode ~= 0 and (MySkillUsedCount < tact_skill or tact_skill == SKILL_ALWAYS or (BerserkMode == 1 and Berserk_SkillAlways == 1))) then
                        local mobskill_level = skill_level
                        if AoEFixedLevel == 1 then
                            mobskill_level = v[3]
                        end
                        mobskill_level = math.min(v[3], mobskill_level)
                        if PickBetterSkill(v, skilltouse, MyEnemy, skill_level) and availsp >= GetSkillInfo(v[2], 3, mobskill_level) and ShouldUseMobSkill(v[2], mobskill_level, MyEnemy, tact_skillclass) then
                            skilltouse = v
                        end
                    elseif (skilltype == DEBUFF_ATK and ChaseDebuffUsed == 0) then
                        if (tact_debuff * -1 == v[2] or (tact_debuff == -1 and BasicDebuffs[v[2]] ~= nil)) then
                            if (availsp - ReserveSP >= GetSkillInfo(v[2], 3, math.min(v[3], skill_level))) then
                                skilltouse = v
                            end
                        end
                    elseif (skilltype == MAIN_ATK
                        and (MySkillUsedCount < tact_skill or tact_skill == SKILL_ALWAYS
                            or (BerserkMode == 1 and Berserk_SkillAlways == 1))
                        and (tact_skillclass < 1 or tact_skillclass == CLASS_MIN_OLD
                            or IsVanilCapriceForS(v[2]))) then
                        if (availsp - ReserveSP >= GetSkillInfo(v[2], 3, math.min(v[3], skill_level))) then
                            skilltouse = v
                        end
                    elseif (skilltype == S_ATK and UseHomunSSkillChase == 1 and (MySkillUsedCount < tact_skill or tact_skill == SKILL_ALWAYS or (BerserkMode == 1 and Berserk_SkillAlways == 1)) and (tact_skillclass == CLASS_S or tact_skillclass == CLASS_BOTH or tact_skillclass == CLASS_MIN_S or ((tact_skillclass == CLASS_COMBO_1 or tact_skillclass == CLASS_COMBO_2) and v[2] == MH_SONIC_CLAW))) then
                        if (availsp - ReserveSP >= GetSkillInfo(v[2], 3, math.min(v[3], skill_level))) then
                            skilltouse = v
                        end
                    elseif (skilltype == COMBO_ATK and UseHomunSSkillChase == 1 and (AutoComboMode == 2 or (AutoComboMode == 1 and (tact_skillclass == CLASS_COMBO_1 or tact_skillclass == CLASS_COMBO_2)) or Berserk_ComboAlways == 1) and (MySkillUsedCount < tact_skill or tact_skill == SKILL_ALWAYS or (BerserkMode == 1 and Berserk_SkillAlways == 1)) and (v[2] == MH_SILVERVEIN_RUSH or tact_skillclass ~= CLASS_COMBO_1)) then
                        if (availsp - ReserveSP >= GetSkillInfo(v[2], 3, math.min(v[3], skill_level))) then
                            skilltouse = v
                        end
                    elseif (skilltype == GRAPPLE_ATK and UseHomunSSkillChase == 1 and (AutoComboMode == 2 or (AutoComboMode == 1 and tact_skillclass > 5) or Berserk_ComboAlways == 1) and (MySkillUsedCount < tact_skill or tact_skill == SKILL_ALWAYS or (BerserkMode == 1 and Berserk_SkillAlways == 1)) and (v[2] == MH_TINDER_BREAKER or (v[2] == MH_CBC and tact_skillclass ~= CLASS_GRAPPLE) or tact_skillclass == CLASS_GRAPPLE_2)) then
                        if (availsp - ReserveSP >= GetSkillInfo(v[2], 3, math.min(v[3], skill_level))) then
                            skilltouse = v
                        end
                    elseif (skilltype == MINION_ATK and UseHomunSSkillChase == 1 and (MySkillUsedCount < tact_skill or tact_skill == SKILL_ALWAYS or (BerserkMode == 1 and Berserk_SkillAlways == 1)) and (tact_skillclass == CLASS_MINION or tact_skillclass == CLASS_MIN_OLD or tact_skillclass == CLASS_MIN_S or LegionClassOK(tact_skillclass))) then
                        if (availsp - ReserveSP >= GetSkillInfo(v[2], 3, math.min(v[3], skill_level))) then
                            skilltouse = v
                        end
                    elseif (skilltype == CLASS_NEW_S and UseHomunSSkillChase == 1 and PickBetterSkill(v, skilltouse, MyEnemy, skill_level) and (MySkillUsedCount < tact_skill or tact_skill == SKILL_ALWAYS or (BerserkMode == 1 and Berserk_SkillAlways == 1)) and (tact_skillclass == CLASS_NEW_S or tact_skillclass == CLASS_BOTH or tact_skillclass == CLASS_S or tact_skillclass == CLASS_MIN_S)) then
                        if (availsp - ReserveSP >= GetSkillInfo(v[2], 3, math.min(v[3], skill_level))) then
                            skilltouse = v
                        end
                    end
                end
            end
        end
        
        -- #################################################################
        -- ### Eleanor Grapple Tactic Fallback - START ###
        if skilltouse[2] == 0 and MyHomunType == ELEANOR and UseEleanorSonicClaw == 1 and (tact_skillclass == CLASS_GRAPPLE or tact_skillclass == CLASS_GRAPPLE_2) then
            if TraceAIEnabled ~= 0 then TraceAI("Eleanor Fallback: No grapple skill usable, checking for Sonic Claw to recover spheres.") end
            local fallbackSkill = MH_SONIC_CRAW
            local fallbackLevel = EleanorSonicClawLevel or SkillList[ELEANOR][MH_SONIC_CRAW]
            -- Sonic Claw costs a sphere and works only in fighting style (CHASE switches style first)
            if availsp - ReserveSP >= GetSkillInfo(fallbackSkill, 3, fallbackLevel) and IsSkillReady(fallbackSkill) then
                if IsInAttackSight(MyID, MyEnemy, fallbackSkill, fallbackLevel) == true then
                    if TraceAIEnabled ~= 0 then TraceAI("Eleanor Fallback: Selecting Sonic Claw.") end
                    skilltouse = {S_ATK, fallbackSkill, fallbackLevel}
                end
            end
        end
        -- ### Eleanor Grapple Tactic Fallback - END ###
        -- #################################################################

        if skilltouse[2] ~= 0 then
            if TraceAIEnabled ~= 0 then TraceAI("Using skill while chasing:"..skilltouse[2]) end
            local slvl = skilltouse[3]
            if skill_level ~= 11 and (AoEFixedLevel ~= 1 or not IsMobSkillType(skilltouse[1])) then
                slvl = skill_level
            end
            DoSkill(skilltouse[2], slvl, MyEnemy)
            if skilltouse[1] == DEBUFF_ATK then
                ChaseDebuffUsed = 1
            end
            MySkillUsedCount = MySkillUsedCount + 1
            NoteSkillUsed(MyEnemy)
        end
    else
        if TraceAIEnabled ~= 0 then TraceAI("Not in range, and can't use chase skill") end
    end
    if (GetTact(TACT_CHASE, MyEnemy) ~= 1) then
        local alt = 0
        if (ChaseGiveUpCount >= 4 and MyPosX[1] == MyPosX[3] and MyPosY[1] == MyPosY[3]) then
            alt = math.random(2)
            if TraceAIEnabled ~= 0 then TraceAI("Using alt movement"..alt) end
        end
        local ex, ey = GetV(V_POSITION, MyEnemy)
        if TraceAIEnabled ~= 0 then TraceAI("State History: "..MyStates[1].." "..MyStates[2].." "..MyStates[3].." "..MyStates[4].." "..MyStates[5]) end
        if TraceAIEnabled ~= 0 then TraceAI("Pos History: "..formatpos(MyPosX[1], MyPosY[1]).." "..formatpos(MyPosX[2], MyPosY[2]).." "..formatpos(MyPosX[3], MyPosY[3]).." "..formatpos(MyPosX[4], MyPosY[4]).." "..formatpos(MyPosX[5], MyPosY[5])) end
        if TraceAIEnabled ~= 0 then TraceAI("Enemy History: "..MyEnemies[1].." "..MyEnemies[2].." "..MyEnemies[3].." "..MyEnemies[4].." "..MyEnemies[5]) end
        if TraceAIEnabled ~= 0 then TraceAI("Enemy Pos History: "..formatpos(EnemyPosX[1], EnemyPosY[1]).." "..formatpos(EnemyPosX[2], EnemyPosY[2]).." "..formatpos(EnemyPosX[3], EnemyPosY[3]).." "..formatpos(EnemyPosX[4], EnemyPosY[4]).." "..formatpos(EnemyPosX[5], EnemyPosY[5])) end
        if TraceAIEnabled ~= 0 then TraceAI("current enemy: "..MyEnemy.." "..formatpos(ex, ey)) end
        local x, y = GetPos(MyID)
        if MyStates[1] == CHASE_ST and MyStates[2] == ATTACK_ST and MyStates[3] == CHASE_ST and MyEnemy == MyEnemies[2] and IsPlayer(MyEnemy) ~= 1 and EnemyPosX[3] == ex and EnemyPosY[3] == ey then
            x, y = AdjustOpp(x, y, ex, ey)
            Unreachable[MyEnemy] = 1
            if TraceAIEnabled ~= 0 then TraceAI("CHASE_ST: We transitioned to attack state vs this target 2 cycles ago, now we're chasing it again, and it hasn't moved! Trying to do AdjustOpp, and deprioritizing monster to prevent loop.") end
        elseif EnemyPosX[3] ~= 0 and EnemyPosY[3] ~= 0 and (ex ~= EnemyPosX[3] or ey ~= EnemyPosY[3]) and MyEnemy == MyEnemies[3] and alt == 0 then
            local dx, dy = ex - EnemyPosX[3], ey - EnemyPosY[3]
            local r = AttackRange(MyID, MySkill, MySkillLevel)
            x, y = Closest(MyID, ex + dx, ey + dy, r, alt)
            x, y = AdjustStandPoint(x, y, ex, ey, r, alt, free)
        else
            x, y = GetStandPoint(MyID, MyEnemy, MySkill, MySkillLevel, alt, free)
            if x == -1 or y == -1 then
                if AttackRange(MyID, MySkill, MySkillLevel) < 2 or alt > 0 then
                    MyState = IDLE_ST
                    Unreachable[MyEnemy] = 1
                    MyEnemy = 0
                    EnemyPosX = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
                    EnemyPosY = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
                    MyDestX, MyDestY = 0, 0
                    if TraceAIEnabled ~= 0 then TraceAI("CHASE_ST -> IDLE_ST : Cannot attack this target, GetStandPoint() reports that all cells around it are occupied.") end
                    ChaseGiveUpCount = 0
                    if (FastChangeCount < FastChangeLimit and FastChange_C2I == 1) then
                        FastChangeCount = FastChangeCount + 1
                        return OnIDLE_ST()
                    end
                else
                    x, y = GetStandPoint(MyID, MyEnemy, MySkill, MySkillLevel, 1, free)
                    if x == -1 or y == -1 then
                        MyState = IDLE_ST
                        Unreachable[MyEnemy] = 1
                        MyEnemy = 0
                        EnemyPosX = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
                        EnemyPosY = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
                        MyDestX, MyDestY = 0, 0
                        if TraceAIEnabled ~= 0 then TraceAI("CHASE_ST -> IDLE_ST : Cannot attack this target, GetStandPoint() can't get an unoccupied cell") end
                        ChaseGiveUpCount = 0
                        if (FastChangeCount < FastChangeLimit and FastChange_C2I == 1) then
                            FastChangeCount = FastChangeCount + 1
                            return OnIDLE_ST()
                        end
                    end
                end
            end
        end
        local ox, oy = GetV(V_POSITION, OwnerID)
        if GetDistanceAPR(OwnerID, x, y) < GetMoveBounds() or (CommandedFightStay == 1 and MyEnemy == CommandedEnemy) then
            if ((x ~= MyDestX or y ~= MyDestY) or GetV(V_MOTION, MyID) ~= MOTION_MOVE) then
                MyDestX, MyDestY = x, y
                Move(MyID, MyDestX, MyDestY)
                if TraceAIEnabled ~= 0 then TraceAI("CHASE_ST -> CHASE_ST : DESTCHANGED_IN "..MyDestX..","..MyDestY.."mypos "..MyPosX[1]..","..MyPosY[1].."owner pos"..ox..","..oy.." enemypos "..ex..","..ey.." GetDistanceAPR="..GetDistanceAPR(OwnerID, x, y)) end
            else
                if TraceAIEnabled ~= 0 then TraceAI("CHASE_ST -> CHASE_ST : Destination not changed "..MyDestX..","..MyDestY.."mypos "..MyPosX[1]..","..MyPosY[1].."owner pos"..ox..","..oy.." enemypos "..ex..","..ey.." GetDistanceAPR="..GetDistanceAPR(OwnerID, x, y)) end
            end
        else --if ChaseGiveUpCount > 4 then
            MyState = IDLE_ST
            Unreachable[MyEnemy] = 1
            MyEnemy = 0
            EnemyPosX = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
            EnemyPosY = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
            MyDestX, MyDestY = 0, 0
            if TraceAIEnabled ~= 0 then TraceAI("CHASE_ST -> IDLE_ST : Following enemy would exceed move bounds."..x..","..y.."mypos "..MyPosX[1]..","..MyPosY[1].."owner pos"..ox..","..oy.." enemypos "..ex..","..ey.." GetDistanceAPR="..GetDistanceAPR(OwnerID, x, y)) end
            ChaseGiveUpCount = 0
            if (FastChangeCount < FastChangeLimit and FastChange_C2I == 1) then
                FastChangeCount = FastChangeCount + 1
                return OnIDLE_ST()
            end
        end
    end
    return
end


function OnATTACK_ST()
    if TraceAIEnabled ~= 0 then TraceAI("OnATTACK_ST MyEnemy: "..MyEnemy.." MyPos "..formatpos(GetPos(MyID)).." ("..GetV(V_MOTION, MyID)..") enemypos "..formatpos(GetPos(MyEnemy)).." ("..GetV(V_MOTION, MyEnemy)..") MyTarget: "..GetV(V_TARGET, MyID)) end
    if (true == IsOutOfSight(MyID, MyEnemy)) then -- first thing's first, if enemy is gone drop it.
        MyState = IDLE_ST
        MyEnemy = 0
        EnemyPosX = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
        EnemyPosY = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
        MySkillUsedCount = 0
        if TraceAIEnabled ~= 0 then TraceAI("ATTACK_ST -> IDLE_ST -- target gone") end
        return OnIDLE_ST()
    end
    if (MOTION_DEAD == GetV(V_MOTION, MyEnemy)) then -- Enemy dead? Okay we're done here - drop it.
        MyState = IDLE_ST
        MyEnemy = 0
        EnemyPosX = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
        EnemyPosY = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
        MySkillUsedCount = 0
        if TraceAIEnabled ~= 0 then TraceAI("ATTACK_ST -> IDLE_ST  Enemy dead") end
        return OnIDLE_ST()
    end
    local mytarg = GetV(V_TARGET, MyID)
    if mytarg ~= MyEnemy and MyStates[1] == ATTACK_ST then
        AttackGiveUpCount = AttackGiveUpCount + 1
        if AttackGiveUpCount > 4 then --MyEnemies[3]==MyEnemy and MyStates[3]==ATTACK_ST and MyStates[2]==ATTACK_ST then
            local tx, ty = GetV(V_POSITION, MyEnemy)
            local x, y = GetV(V_POSITION, MyID)
            if AttackGiveUpCount < 7 then
                Move(MyID, tx, ty)
                if TraceAIEnabled ~= 0 then TraceAI("ATTACK_ST: We've been attacking for 5 cycles, but we still haven't attacked! Something is wrong - Moving to monster cell") end
            elseif AttackGiveUpCount < AttackGiveUp then
                local nx, ny = AdjustOpp(x, y, tx, ty)
                Move(MyID, tx, ty)
                if TraceAIEnabled ~= 0 then TraceAI("ATTACK_ST: We've been attacking for 3 cycles, but we still haven't attacked! Something is wrong - Moving to adjust opposite") end
            elseif AttackGiveUpCount > AttackGiveUp and MyEnemies[AttackGiveUp] == MyEnemy and MyStates[AttackGiveUp] == ATTACK_ST then
                MyState = IDLE_ST
                Unreachable[MyEnemy] = 1
                MyEnemy = 0
                EnemyPosX = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
                EnemyPosY = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
                MySkillUsedCount = 0
                if TraceAIEnabled ~= 0 then TraceAI("ATTACK_ST -> IDLE_ST - We've been attacking for 5 cycles, tried moving around, and still haven't attacked it. Marking unreachable") end
                return OnIDLE_ST()
            end
        end
    else --We have attacked it successfully
        if GetV(V_MOTION, MyEnemy) == MOTION_DAMAGE then
            local t = 1
            for i, v in ipairs(GetActors()) do
                if v ~= MyID then
                    if GetV(V_TARGET, v) == MyEnemy then
                        t = 0
                        break
                    end
                end
            end
            if t == 1 then
                AttackTimeout = GetTick() + AttackTimeLimit
                if TraceAIEnabled ~= 0 then TraceAI("AttackTimeout Reset - we're clearly attacking successfully") end
            end
        end
    end
    if (AttackTimeout < GetTick() and AttackTimeLimit > 0 and not (CommandedFightStay == 1 and MyEnemy == CommandedEnemy)) then -- Attack time limit reached.
        MyState = FOLLOW_ST
        Unreachable[MyEnemy] = 1
        MyEnemy = 0
        EnemyPosX = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
        EnemyPosY = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
        MySkillUsedCount = 0
        if TraceAIEnabled ~= 0 then TraceAI("ATTACK_ST -> FOLLOW_ST -- attack timeout reached, so we're probably posbugged. Dropping target and returning to owner in the hope that that sorts it out") end
        return OnFOLLOW_ST()
    end

    local aggro = GetAggroCount()
    if (aggro > UseBerserkMobbed and UseBerserkMobbed > 0) then
        BerserkMode = 1
    end
    DoAutoBuffs(2)
    local skill, level
    if UseSkillOnly == 1 then
        skill, level = GetAtkSkill(MyID)
    elseif MySkill ~= 0 then
        skill, level = MySkill, MySkillLevel
    else
        skill, level = nil, nil
    end
    if (false == IsInAttackSight(MyID, MyEnemy, skill, level)) then -- Check if we can attack enemy, if not back to chase
        ResetCounters()
        MyState = CHASE_ST
        if TraceAIEnabled ~= 0 then TraceAI("ATTACK_ST -> CHASE_ST  : ENEMY_OUTATTACKSIGHT_IN MyEnemy: "..MyEnemy.." distance to "..GetDistanceA(MyID, MyEnemy)) end
        if (FastChangeCount < FastChangeLimit and FastChange_A2C == 1) then
            FastChangeCount = FastChangeCount + 1
            return OnCHASE_ST()
        end
    end
    if (MyAttackStanceX == 0) then
        local x, y = GetV(V_POSITION, MyID)
        MyAttackStanceX, MyAttackStanceY = x, y
        logappend("AAI_DANCE", "Attack Stance set to "..MyDestX..","..MyDestY.." current pos: "..x..","..y)
    end
    if (UseAutoPushback > 0) then
        if DoAutoPushback(MyID) == nil then
            return
        end
    end
    OnAttackStart()
    local tact_skill, tact_debuff, tact_sp, tact_skillclass = CapSkillTactic(GetTact(TACT_SKILL, MyEnemy), MyEnemy), GetTact(TACT_DEBUFF, MyEnemy), GetTact(TACT_SP, MyEnemy), GetTact(TACT_SKILLCLASS, MyEnemy)
    local skill_level

    -- Begin skill selection routine
    local skilltouse = {-1, 0, 0}
    
    if (1 == 1) then --non paniced attack
        if (MySkill == 0 and UseAttackSkill == 1 and GetTick() >= AutoSkillTimeout) then
            if (tact_skill < 0) then -- Negative value of TACT_SKILL -> 1 cast of skill
                skill_level = tact_skill * -1 -- with level = to the absolute value of the
                tact_skill = 1 -- value of TACT_SKILL.
            else
                skill_level = 11
            end
            local TargetedSkills = GetTargetedSkills(MyID)
            if TraceAIEnabled ~= 0 then TraceAI("Begin autoskill routine") end
            local availsp = GetV(V_SP, MyID)
            local eleanorSaveSP = false
            if BerserkMode ~= 1 or Berserk_IgnoreMinSP ~= 1 then
                availsp = availsp - tact_sp
            end
            for i, v in ipairs(TargetedSkills) do
                local skilltype = v[1]
                if TraceAIEnabled ~= 0 then TraceAI("skilltype "..skilltype.." MySkillUsedCount "..MySkillUsedCount.." tact_skill "..tact_skill.." tact_skillclass"..tact_skillclass.."v"..v[1].." "..v[2].." "..v[3]) end
                if v[2] ~= 0 and SkillElementOKFor(v[2], MyEnemy) then
                    if IsInAttackSight(MyID, MyEnemy, v[2], v[3]) == true then
                        if (IsMobSkillType(skilltype) and UseHomunSSkillAttack == 1 and AutoMobMode ~= 0 and (MySkillUsedCount < tact_skill or tact_skill == SKILL_ALWAYS or (BerserkMode == 1 and Berserk_SkillAlways == 1))) then
                            local mobskill_level = skill_level
                            if AoEFixedLevel == 1 then
                                mobskill_level = v[3]
                            end
                            mobskill_level = math.min(v[3], mobskill_level)
                            -- Eleanor: when a pack is worth her AoE but SP is short, don't start a Sonic Claw chain (its small costs keep SP under the AoE's price)
                            if skilltype == CLASS_NEW_MOB and MyHomunType == ELEANOR and v[2] == MH_THE_ONE_FIGHTER_RISES
                                and availsp < GetSkillInfo(v[2], 3, mobskill_level) and ShouldUseMobSkill(v[2], mobskill_level, MyEnemy, tact_skillclass) then
                                eleanorSaveSP = true
                            end
                            if PickBetterSkill(v, skilltouse, MyEnemy, skill_level) and availsp >= GetSkillInfo(v[2], 3, mobskill_level) and ShouldUseMobSkill(v[2], mobskill_level, MyEnemy, tact_skillclass) then
                                skilltouse = v
                            end
                        elseif (skilltype == DEBUFF_ATK and not (v[2] == MH_VOLCANIC_ASH and skilltouse[2] == MH_LAVA_SLIDE) and AttackDebuffUsed < AttackDebuffLimit and (IsFriendOrSelf(GetV(V_TARGET, MyEnemy)) == 1 or AttackDebuffWhenAttacked ~= 1)) then
                            if (tact_debuff == v[2] or (tact_debuff == 1 and BasicDebuffs[v[2]] ~= nil)
                                or (v[2] == MH_VOLCANIC_ASH and UseDieterAshAsAttack == 1 and tact_skill ~= SKILL_NEVER
                                    and (MySkillUsedCount < tact_skill or tact_skill == SKILL_ALWAYS or (BerserkMode == 1 and Berserk_SkillAlways == 1)))) then
                                if (availsp - ReserveSP >= GetSkillInfo(v[2], 3, math.min(v[3], skill_level))) then
                                    skilltouse = v
                                end
                            end
                        elseif (skilltype == MAIN_ATK
                            and (MySkillUsedCount < tact_skill or tact_skill == SKILL_ALWAYS
                                or (BerserkMode == 1 and Berserk_SkillAlways == 1))
                            and (tact_skillclass < 1 or tact_skillclass == CLASS_MIN_OLD
                                or IsVanilCapriceForS(v[2]))) then
                            if (availsp - ReserveSP >= GetSkillInfo(v[2], 3, math.min(v[3], skill_level))) then
                                skilltouse = v
                            end
                        elseif (skilltype == S_ATK and UseHomunSSkillAttack == 1 and (MySkillUsedCount < tact_skill or tact_skill == SKILL_ALWAYS or (BerserkMode == 1 and Berserk_SkillAlways == 1)) and (tact_skillclass == CLASS_S or tact_skillclass == CLASS_BOTH or tact_skillclass == CLASS_MIN_S or ((tact_skillclass == CLASS_COMBO_1 or tact_skillclass == CLASS_COMBO_2) and v[2] == MH_SONIC_CLAW))) then
                            if (availsp - ReserveSP >= GetSkillInfo(v[2], 3, math.min(v[3], skill_level))) then
                                skilltouse = v
                            end
                        elseif (skilltype == COMBO_ATK and UseHomunSSkillAttack == 1 and (AutoComboMode == 2 or (AutoComboMode == 1 and (tact_skillclass == CLASS_COMBO_1 or tact_skillclass == CLASS_COMBO_2)) or Berserk_ComboAlways == 1) and (MySkillUsedCount < tact_skill or tact_skill == SKILL_ALWAYS or (BerserkMode == 1 and Berserk_SkillAlways == 1)) and (v[2] == MH_SILVERVEIN_RUSH or tact_skillclass ~= CLASS_COMBO_1)) then
                            if (availsp - ReserveSP >= GetSkillInfo(v[2], 3, math.min(v[3], skill_level))) then
                                skilltouse = v
                            end
                        elseif (skilltype == GRAPPLE_ATK and UseHomunSSkillAttack == 1 and (AutoComboMode == 2 or (AutoComboMode == 1 and tact_skillclass > 5) or Berserk_ComboAlways == 1) and (MySkillUsedCount < tact_skill or tact_skill == SKILL_ALWAYS or (BerserkMode == 1 and Berserk_SkillAlways == 1)) and (v[2] == MH_TINDER_BREAKER or (v[2] == MH_CBC and tact_skillclass ~= CLASS_GRAPPLE) or tact_skillclass == CLASS_GRAPPLE_2)) then
                            if (availsp - ReserveSP >= GetSkillInfo(v[2], 3, math.min(v[3], skill_level))) then
                                skilltouse = v
                            end
                        elseif (skilltype == MINION_ATK and UseHomunSSkillAttack == 1 and (MySkillUsedCount < tact_skill or tact_skill == SKILL_ALWAYS or (BerserkMode == 1 and Berserk_SkillAlways == 1)) and (tact_skillclass == CLASS_MINION or tact_skillclass == CLASS_MIN_OLD or tact_skillclass == CLASS_MIN_S or LegionClassOK(tact_skillclass))) then
                            if (availsp - ReserveSP >= GetSkillInfo(v[2], 3, math.min(v[3], skill_level))) then
                                skilltouse = v
                            end
                        elseif (skilltype == CLASS_NEW_S and UseHomunSSkillAttack == 1 and PickBetterSkill(v, skilltouse, MyEnemy, skill_level) and (MySkillUsedCount < tact_skill or tact_skill == SKILL_ALWAYS or (BerserkMode == 1 and Berserk_SkillAlways == 1)) and (tact_skillclass == CLASS_NEW_S or tact_skillclass == CLASS_BOTH or tact_skillclass == CLASS_S or tact_skillclass == CLASS_MIN_S)) then
                            if (availsp - ReserveSP >= GetSkillInfo(v[2], 3, math.min(v[3], skill_level))) then
                                skilltouse = v
                            end
                        end
                    end
                end
            end
            if skilltouse[2] == MH_SONIC_CRAW and (eleanorSaveSP or EleanorPackSkipsSonicClaw(MyEnemy)) then
                skilltouse = {-1, 0, 0}
            end
            if TraceAIEnabled ~= 0 then TraceAI("skill selected "..skilltouse[2]) end

            -- #################################################################
            -- ### Eleanor Grapple Tactic Fallback - START ###
            if skilltouse[2] == 0 and MyHomunType == ELEANOR and UseEleanorSonicClaw == 1 and (tact_skillclass == CLASS_GRAPPLE or tact_skillclass == CLASS_GRAPPLE_2) then
                if TraceAIEnabled ~= 0 then TraceAI("Eleanor Fallback: No grapple skill usable, checking for Sonic Claw to recover spheres.") end
				local fallbackSkill = MH_SONIC_CRAW
            	local fallbackLevel = EleanorSonicClawLevel or SkillList[ELEANOR][MH_SONIC_CRAW]
                -- in ATTACK_ST nothing switches style, so only while already in fighting style
                if availsp - ReserveSP >= GetSkillInfo(fallbackSkill, 3, fallbackLevel) and EleanorMode == FIGHTING_MODE and IsSkillReady(fallbackSkill) then
                    if IsInAttackSight(MyID, MyEnemy, fallbackSkill, fallbackLevel) == true then
                        if TraceAIEnabled ~= 0 then TraceAI("Eleanor Fallback: Selecting Sonic Claw.") end
                        skilltouse = {S_ATK, fallbackSkill, fallbackLevel}
                    end
                end
            end
            -- ### Eleanor Grapple Tactic Fallback - END ###
            -- #################################################################
            if skilltouse[2] == 0 and tact_skill ~= SKILL_NEVER and EleanorShouldLeaveGrappling(availsp) then
                if TraceAIEnabled ~= 0 then TraceAI("Eleanor: no spheres in grappling style and nothing hits her; switching to fighting style") end
                logappend("AAI_SKILLFAIL", "Eleanor: no spheres in grappling style and no hit taken; Style Change to fighting")
                DoSkill(MH_STYLE_CHANGE, 1, MyID, 8)
            end
        end
        -- Now we finalize the selection
        if skilltouse[1] ~= -1 then
            MySkill = skilltouse[2]
            if (IsHomun(MyID) == 1 and skill_level ~= 11 and (not IsMobSkillType(skilltouse[1]) or AoEFixedLevel ~= 1)) then --no need to check what skill
                MySkillLevel = skill_level --Only homuns can use non-max level
            else --and they dont have any mob/debuffs
                MySkillLevel = skilltouse[3]
            end
            if (skilltouse[1] == DEBUFF_ATK) then
                AttackDebuffUsed = AttackDebuffUsed + 1
            else
                MySkillUsedCount = MySkillUsedCount + 1
                NoteSkillUsed(MyEnemy)
            end
        end
    end

    -- Now we resolve it
    if (UseSkillOnly ~= 1) then
        Attack(MyID, MyEnemy)
        if TraceAIEnabled ~= 0 then TraceAI("Normal attack vs: "..MyEnemy) end
        -- Some clients never expose our attack motion. Estimate from attack commands, but
        -- credit at most one attempt per interval, not one per AI call or dance command.
        if MyHomunType == ELEANOR and EleanorMode == FIGHTING_MODE and GetTick() >= nextEleanorSphereAttack then
            nextEleanorSphereAttack = GetTick() + SphereTrackInterval
            MySpheres = math.min(10, MySpheres + 1 / SphereTrackFactor)
            UpdateTimeoutFileThrottled()
        end
    end

    if (MySkill ~= 0) then
        if TraceAIEnabled ~= 0 then TraceAI("Skill Attack: "..MySkill.." target: "..MyEnemy.." level:"..MySkillLevel) end
        local SkillTarget = MyEnemy
        local SkillTargetX, SkillTargetY = nil, nil
        -- the target itself shrugs off this AoE's element (it got picked for the pack around it):
        -- aim where the monsters that do get hurt are, even with AoEMaximizeTargets off
        local elementAim = MySkill ~= 0 and SkillAOEInfo[MySkill] ~= nil and not IsCasterCenteredAoE(MySkill)
            and not SkillElementOK(MySkill, MyEnemy)
        if (MySkill == MA_SHARPSHOOTING and AoEMaximizeTargets == 1) then
            target, hitcount = GetBestFASTarget(MyID)
            if TraceAIEnabled ~= 0 then TraceAI(target.." - "..hitcount) end
            if hitcount > 0 and target ~= -1 then
                SkillTarget = target
            elseif hitcount == 0 then
                MySkill = 0
            end
            if TraceAIEnabled ~= 0 then TraceAI("Skill Attack: "..MySkill.." (FAS) target: "..SkillTarget.." enemy: "..MyEnemy) end
        elseif (MySkill == ML_BRANDISH and AoEMaximizeTargets == 1) then
            target = GetBestBrandishTarget(MyID)
            if target ~= -1 then
                SkillTarget = target
            end
            if TraceAIEnabled ~= 0 then TraceAI("Skill Attack: "..MySkill.." (brandish) target: "..SkillTarget.." enemy: "..MyEnemy) end
        elseif (MySkill == MH_HEILIGE_STANGE or MySkill == MS_BOWLINGBASH or (MySkill ~= 0 and SkillAOEInfo[MySkill] ~= nil and GetSkillInfo(MySkill, 7) == 1 and not IsCasterCenteredAoE(MySkill))) and (AoEMaximizeTargets == 1 or elementAim) then
            target = GetBestAoETarget(MyID, MySkill, MySkillLevel)
            if target ~= -1 then
                SkillTarget = target
            end
            if TraceAIEnabled ~= 0 then TraceAI("Skill Attack: "..MySkill.." (aoe target) target: "..SkillTarget.." enemy: "..MyEnemy) end
        elseif ((MySkill ~= 0 and SkillAOEInfo[MySkill] ~= nil and GetSkillInfo(MySkill, 7) == 2 and MySkill ~= MH_VOLCANIC_ASH and (AoEMaximizeTargets == 1 or elementAim)) or (MySkill == MH_VOLCANIC_ASH and AshMaximizeTargets == 1)) then
            targx, targy = GetBestAoECoord(MyID, MySkill, MySkillLevel)
            if targx ~= -1 then
                SkillTargetX, SkillTargetY = targx, targy
            end
            if TraceAIEnabled ~= 0 then TraceAI("Skill Attack: "..MySkill.." (brandish) target: "..SkillTarget.." enemy: "..MyEnemy) end
        end
        if MySkill ~= 0 then
            DoSkill(MySkill, MySkillLevel, SkillTarget, -1, SkillTargetX, SkillTargetY)
        end
    end
    local comboPending = false
    if EleanorComboDance ~= 1 and MyHomunType == ELEANOR and (ComboSCTimeout > GetTick() or ComboSVTimeout > GetTick()) then
        -- only hold the dance back while the follow-up can really be cast; otherwise the window just wastes attacks
        local nextCombo = ComboSCTimeout > GetTick() and MH_SILVERVEIN_RUSH or MH_MIDNIGHT_FRENZY
        local lv = GetCastableSkillLevel(nextCombo, 5)
        comboPending = lv > 0 and IsSkillReady(nextCombo, true) and GetV(V_SP,MyID) >= GetSkillInfo(nextCombo,3,lv)
    end
    if not comboPending and ((UseSkillOnly ~= 1 and UseDanceAttack == 1 and GetV(V_SP, MyID) >= DanceMinSP) or (BerserkMode == 1 and Berserk_Dance == 1) or (panicmode == 1 and Panic_UseDanceAttack == 1 and HPPercent(MyID) > FleeHP)) and (IsHomun(MyID) == 1 and MySkill == 0) and GetDistanceRect(MyEnemy, OwnerID) < 13 then
        local nx, ny = GetDanceCell(MyAttackStanceX, MyAttackStanceY, MyEnemy)
        if GetDistanceAPR(OwnerID, nx, ny) >= GetMoveBounds() then
            logappend("AAI_DANCE", "Dance attack canceled, too close to move bounds "..GetDistanceAPR(OwnerID, nx, ny).." "..GetMoveBounds())
        else
            logappend("AAI_DANCE", "Dancing between "..MyAttackStanceX..","..MyAttackStanceY.." and "..nx..","..ny)
            Move(MyID, nx, ny)
            Attack(MyID, MyEnemy)
            Move(MyID, MyAttackStanceX, MyAttackStanceY)
        end
    end
    MySkill = 0
    MySkillLevel = 0
end

-------------------
-- TANK ROUTINES --
-------------------

function	OnTANKCHASE_ST ()
	if (UseSkillOnly==1) then
		skill,level=GetAtkSkill(MyID)
	elseif (UseSkillOnly==-1) then
		skill,level=GetAtkSkill(MyID)
		if (GetV(V_SP,MyID)-GetTact(TACT_SP,MyEnemy) < GetSkillInfo(skill,3,level)) then
			skill,level,sp=nil,nil,nil
		end
	else
		skill,level,sp=nil,nil,nil
	end
	if TraceAIEnabled ~= 0 then TraceAI ("OnTANKCHASE_ST") end
	if (true == IsOutOfSight(MyID,MyEnemy) or (ChaseGiveUpCount > ChaseGiveUp and GetV(V_MOTION,MyID)~=MOTION_MOVE)) then	-- ENEMY_OUTSIGHT_IN
		if (ChaseGiveUpCount>ChaseGiveUp) then
			Unreachable[MyEnemy]=1
		end
		
		MyState = IDLE_ST
		MyEnemy = 0
		EnemyPosX = {0,0,0,0,0,0,0,0,0,0}
		EnemyPosY = {0,0,0,0,0,0,0,0,0,0}
		MyDestX, MyDestY = 0,0
		if TraceAIEnabled ~= 0 then TraceAI ("TANKCHASE_ST -> IDLE_ST : ENEMY_OUTSIGHT_IN") end
		ChaseGiveUpCount=0
		
		return
	end
	if (true == IsInAttackSight(MyID,MyEnemy)) then  -- ENEMY_INATTACKSIGHT_IN
		ChaseGiveUpCount=0
		if(IsNotKS(MyID,MyEnemy)==1) then
			MyState = TANK_ST
			MySkillUsedCount=0
			if TraceAIEnabled ~= 0 then TraceAI ("TANKCHASE_ST -> TANK_ST : ENEMY_INATTACKSIGHT_IN") end
			return OnTANK_ST()
		else
			MyState = IDLE_ST
			MyEnemy = 0
			EnemyPosX = {0,0,0,0,0,0,0,0,0,0}
			EnemyPosY = {0,0,0,0,0,0,0,0,0,0}
			MyDestX, MyDestY = 0,0
			if TraceAIEnabled ~= 0 then TraceAI ("TANKCHASE_ST -> IDLE_ST : Enemy is taken") end
		end
		
		return
	end
	if TraceAIEnabled ~= 0 then TraceAI("Tank chase: Can we skill while chasing?") end
	if UseSkillOnly == -1 and (GetTick() >= AutoSkillTimeout) then
		local dist=GetDistanceA(MyID,MyEnemy)
		local tact_debuff,tact_skill,tact_sp,tact_skillclass=GetTact(TACT_DEBUFF,MyEnemy),CapSkillTactic(GetTact(TACT_SKILL,MyEnemy),MyEnemy),GetTact(TACT_SP,MyEnemy),GetTact(TACT_SKILLCLASS,MyEnemy)
		local skilltouse={-1,0,0}
		local SkillList=GetTargetedSkills(MyID)
		if TraceAIEnabled ~= 0 then TraceAI("Begin autoskill while tank chasing routine") end
		local skill_level
		if (tact_skill < 0) then		-- Negative value of TACT_SKILL -> 1 cast of skill
			skill_level=tact_skill*-1	-- with level = to the absolute value of the
			tact_skill=1			-- value of TACT_SKILL.
		else
			skill_level=11
		end
		for i,v in ipairs(SkillList) do

			local skilltype=v[1]
			if v[2]~=0 and SkillElementOKFor(v[2],MyEnemy) then
				--logappend("AAI_Chase","skilltype ".. skilltype.." MySkillUsedCount "..MySkillUsedCount.." tact_skill ".. tact_skill.." tact_skillclass ".. tact_skillclass.."v"..v[1].." "..v[2].." "..v[3])
				if (GetV(V_SP,MyID) >= tact_sp+GetSkillInfo(v[2],3,math.min(v[3],skill_level)) and GetSkillInfo(v[2],2,math.min(v[3],skill_level)) >= dist) then 
				--TraceAI("skilltype ".. skilltype.." MySkillUsedCount "..MySkillUsedCount.." tact_skill ".. tact_skill.."v"..v[1].." "..v[2].." "..v[3])
					if (skilltype == MOB_ATK and (MySkillUsedCount < tact_skill or tact_skill==SKILL_ALWAYS or (BerserkMode==1 and Berserk_SkillAlways==1))) then
						if (tact_skillclass == CLASS_MOB) then
							if (skilltouse[1] < 2) then
								skilltouse=v
							end
						end
					elseif (skilltype ==DEBUFF_ATK and ChaseDebuffUsed==0) then
						if (tact_debuff*-1 == v[2] or (tact_debuff==1 and BasicDebuffs[v[2]]~=nil)) then
							skilltouse=v
						end
					elseif (skilltype==MAIN_ATK and (MySkillUsedCount < tact_skill or tact_skill==SKILL_ALWAYS or (BerserkMode==1 and Berserk_SkillAlways==1)) and (tact_skillclass~=CLASS_S or IsVanilCapriceForS(v[2]))) then
						skilltouse=v
					elseif (skilltype==S_ATK and UseHomunSSkillChase==1 and (MySkillUsedCount < tact_skill or tact_skill==SKILL_ALWAYS or (BerserkMode==1 and Berserk_SkillAlways==1)) and tact_skillclass~=CLASS_OLD) then
						skilltouse=v
					end
				end
			end
		end
		if skilltouse[2]~=0 then
			if TraceAIEnabled ~= 0 then TraceAI("Using skill while tank chasing:"..skilltouse[2]) end
			local slvl=skilltouse[3]
			if skill_level~=11 then
				slvl=skill_level
			end
			DoSkill(skilltouse[2],slvl,MyEnemy,-1)
			if skilltouse[1] == DEBUFF_ATK then
				ChaseDebuffUsed=1
			end
			MySkillUsedCount=MySkillUsedCount+1
		end
	else
		if TraceAIEnabled ~= 0 then TraceAI("Not in range, and can't use chase skill") end
	end
	ChaseGiveUpCount=ChaseGiveUpCount+1
	MyDestX, MyDestY =  GetStandPoint(MyID,MyEnemy,MySkill,MySkillLevel,alt)
	if MyDestX==-1 or MyDestY==1 then
		Unreachable[MyEnemy]=1
		MyState = IDLE_ST
		MyEnemy = 0
		EnemyPosX = {0,0,0,0,0,0,0,0,0,0}
		EnemyPosY = {0,0,0,0,0,0,0,0,0,0}
		MyDestX, MyDestY = 0,0
		if TraceAIEnabled ~= 0 then TraceAI ("TANKCHASE_ST -> IDLE_ST : target is surrounded so GetStandPoint can't find valid cell. Target dropped and deprioritized") end
		ChaseGiveUpCount=0
	end
	if (GetTact(TACT_CHASE,MyEnemy)~=1) then
		Move (MyID,MyDestX,MyDestY)
		if TraceAIEnabled ~= 0 then TraceAI ("TANKCHASE_ST -> TANKCHASE_ST : DESTCHANGED_IN"..MyDestX.." "..MyDestY) end
	end
	return
end 

function OnTANK_ST()
	if (GetV(V_MOTION,MyEnemy)==MOTION_DEAD or IsOutOfSight(MyID,MyEnemy)) then
		MyState=IDLE_ST
		if TraceAIEnabled ~= 0 then TraceAI("TANK_ST->IDLE_ST - Target dead or out of sight") end
		return
	end
	if (GetV(V_TARGET,MyEnemy)~=MyID and (TankHitTimeout + 2500) < GetTick()) then
		if (IsInAttackSight(MyID,MyEnemy)==true) then
			Attack(MyID,MyEnemy)
			TankHitTimeout = GetTick()
		else
			MyState=TANKCHASE_ST
			if TraceAIEnabled ~= 0 then TraceAI("TANK_ST->TANKCHASE_ST - Target out of range") end
		end
		return
	end
	if GetV(V_TARGET,MyEnemy)==MyID then
		if TraceAIEnabled ~= 0 then TraceAI("TANK_ST->IDLE_ST - Target is tanked successfully") end
		MyState=IDLE_ST
	end
end

--------------------
--- REST ROUTINE ---
--------------------
function	OnREST_ST ()
	if TraceAIEnabled ~= 0 then TraceAI("OnREST_ST") end
	if (DoIdleTasks()==nil) then
		return
	end
	if SuperPassive~=1 then
		local	object = SelectEnemy(GetFriendTargets())
		if (object ~= 0) then		--Check for monsters attacking owner
			MyState = CHASE_ST
			MyEnemy = object
			if TraceAIEnabled ~= 0 then TraceAI ("REST_ST -> CHASE_ST : MYOWNER_ATTACKED_IN") end
			return 
		end
		object = SelectEnemy(GetEnemyList(MyID,0))	
		if (object ~= 0) then
			MyState = CHASE_ST
			MyEnemy = object
			if TraceAIEnabled ~= 0 then TraceAI ("REST_ST -> CHASE_ST : ATTACKED_IN") end
			return
		end
	end
	
	--If theres nothing else to do, return to the "rest station"
	
	x,y=GetV(V_POSITION,MyID)
	ox,oy=GetV(V_POSITION,OwnerID)
	xoff=x-ox
	yoff=y-oy
	if TraceAIEnabled ~= 0 then TraceAI(xoff.." "..ox.." "..x) end
	if (GetV(V_MOTION,OwnerID)~=MOTION_SIT) then
		MyState=IDLE_ST
		if TraceAIEnabled ~= 0 then TraceAI("REST_ST -> IDLE_ST: Owner stood up") end
	elseif (xoff~=RestXOff or yoff~=RestYOff) then
		MyDestX=ox+RestXOff
		MyDestY=oy+RestYOff
		if TraceAIEnabled ~= 0 then TraceAI("REST_ST -> REST_ST: moving from "..formatpos(x,y).." to "..formatpos(MyDestX,MyDestY)) end
		Move(MyID,MyDestX,MyDestY)
	else
		if TraceAIEnabled ~= 0 then TraceAI("REST_ST -> REST_ST: At rest station") end
	end
end

-----------------------------
---Friend motion routines ---
-----------------------------
function	OnFRIEND_CIRCLE_ST()
	x,y = GetV(V_POSITION,MyID)
	dist = GetDistance(x,y,NewFriendX,NewFriendY)
	if TraceAIEnabled ~= 0 then TraceAI("OnFRIEND_CIRCLE_ST"..x..","..y.." "..dist) end 
	if FriendCircleIter == 0 then
		if dist > 2 then
			Move(MyID,NewFriendX,NewFriendY)
			FriendCircleTimeout=FriendCircleTimeout+1
			if FriendCircleTimeout > 16 then
				MyState=IDLE_ST
				if TraceAIEnabled ~= 0 then TraceAI("Dropping circle attempt, timeout exceeded") end
			end
			return
		else
			FriendCircleIter=1
		end
	end
	if FriendCircleIter ==1 then
		if x==NewFriendX and y==NewFriendY-2 then
			FriendCircleIter=2
			FriendCircleTimeout=0
		else 
		 	Move(MyID,NewFriendX,NewFriendY-2)
		 	FriendCircleTimeout=FriendCircleTimeout+1
		 	if FriendCircleTimeout>4 then
		 		FriendCircleIter=2
				FriendCircleTimeout=0
		 		if TraceAIEnabled ~= 0 then TraceAI("giving up on circle step 1") end	
		 	end
		 	return
		end
	end
	if FriendCircleIter ==2 then
		if x==NewFriendX-2 and y==NewFriendY then
			FriendCircleIter=3
			FriendCircleTimeout=0
		else 
		 	Move(MyID,NewFriendX-2,NewFriendY)
		 	FriendCircleTimeout=FriendCircleTimeout+1
		 	if FriendCircleTimeout>4 then
		 		FriendCircleIter=3
				FriendCircleTimeout=0
		 		if TraceAIEnabled ~= 0 then TraceAI("giving up on circle step 2") end	
		 	end
		 	return
		end
	end
	if FriendCircleIter ==3 then
		if x==NewFriendX and y==NewFriendY+2 then
			FriendCircleIter=4
			FriendCircleTimeout=0
		else 
			Move(MyID,NewFriendX,NewFriendY+2)
			FriendCircleTimeout=FriendCircleTimeout+1
			if FriendCircleTimeout>4 then
				FriendCircleIter=4
				FriendCircleTimeout=0
				if TraceAIEnabled ~= 0 then TraceAI("giving up on circle step 3") end	
			end
			return
		end
	end
	if FriendCircleIter ==4 then
		if x==NewFriendX+2 and y==NewFriendY then
			FriendCircleIter=5
			FriendCircleTimeout=0
		else 
			Move(MyID,NewFriendX+2,NewFriendY)
			FriendCircleTimeout=FriendCircleTimeout+1
			if FriendCircleTimeout>4 then
				FriendCircleIter=5
				FriendCircleTimeout=0
				if TraceAIEnabled ~= 0 then TraceAI("giving up on circle step 4") end	
			end
			return
		end
	end
	if FriendCircleIter == 5 then
		if x==NewFriendX and y==NewFriendY-2 then
			FriendCircleIter=0
			FriendCircleTimeout=0
			MyState=IDLE_ST
			if TraceAIEnabled ~= 0 then TraceAI("Circle completed") end
			return
		else 
			Move(MyID,NewFriendX,NewFriendY-2)
			FriendCircleTimeout=FriendCircleTimeout+1
			if FriendCircleTimeout>4 then
				FriendCircleIter=0
				FriendCircleTimeout=0
				MyState=IDLE_ST
				if TraceAIEnabled ~= 0 then TraceAI("giving up on circle step 5") end	
			end
			return
		end
	end
end

function	OnFRIEND_CROSS_ST()
	x,y = GetV(V_POSITION,MyID)
	dist = GetDistance(x,y,NewFriendX,NewFriendY)
	if TraceAIEnabled ~= 0 then TraceAI("OnFRIEND_CROSS_ST"..x..","..y.." "..dist) end 
	if FriendCircleIter == 0 then
		if dist > 2 then
			Move(MyID,NewFriendX,NewFriendY)
			FriendCircleTimeout=FriendCircleTimeout+1
			if FriendCircleTimeout > 16 then
				MyState=IDLE_ST
				if TraceAIEnabled ~= 0 then TraceAI("Dropping cross attempt, timeout exceeded") end
			end
			return
		else
			FriendCircleIter=1
		end
	end
	if FriendCircleIter ==1 then
		if x==NewFriendX-2 and y==NewFriendY then
			FriendCircleIter=2
			FriendCircleTimeout=0
		else 
		 	Move(MyID,NewFriendX-2,NewFriendY)
		 	FriendCircleTimeout=FriendCircleTimeout+1
		 	if FriendCircleTimeout>4 then
		 		FriendCircleIter=2
				FriendCircleTimeout=0
		 		if TraceAIEnabled ~= 0 then TraceAI("giving up on cross step 1") end	
		 	end
		 	return
		end
	end
	if FriendCircleIter ==2 then
		if x==NewFriendX+2 and y==NewFriendY then
			FriendCircleIter=3
			FriendCircleTimeout=0
		else 
		 	Move(MyID,NewFriendX+2,NewFriendY)
		 	FriendCircleTimeout=FriendCircleTimeout+1
		 	if FriendCircleTimeout>4 then
		 		FriendCircleIter=3
				FriendCircleTimeout=0
		 		if TraceAIEnabled ~= 0 then TraceAI("giving up on cross step 2") end	
		 	end
		 	return
		end
	end
	if FriendCircleIter ==3 then
		if x==NewFriendX-2 and y==NewFriendY then
			FriendCircleIter=4
			FriendCircleTimeout=0
		else 
			Move(MyID,NewFriendX-2,NewFriendY)
			FriendCircleTimeout=FriendCircleTimeout+1
			if FriendCircleTimeout>4 then
				FriendCircleIter=4
				FriendCircleTimeout=0
				if TraceAIEnabled ~= 0 then TraceAI("giving up on cross step 3") end	
			end
			return
		end
	end
	if FriendCircleIter ==4 then
		if x==NewFriendX+2 and y==NewFriendY then
			FriendCircleIter=5
			FriendCircleTimeout=0
		else 
			Move(MyID,NewFriendX+2,NewFriendY)
			FriendCircleTimeout=FriendCircleTimeout+1
			if FriendCircleTimeout>4 then
				FriendCircleIter=5
				FriendCircleTimeout=0
				if TraceAIEnabled ~= 0 then TraceAI("giving up on cross step 4") end	
			end
			return
		end
	end
	if FriendCircleIter == 5 then
		if x==NewFriendX-2 and y==NewFriendY then
			FriendCircleIter=0
			FriendCircleTimeout=0
			MyState=IDLE_ST
			if TraceAIEnabled ~= 0 then TraceAI("Circle completed") end
			return
		else 
			Move(MyID,NewFriendX-2,NewFriendY)
			FriendCircleTimeout=FriendCircleTimeout+1
			if FriendCircleTimeout>4 then
				FriendCircleIter=0
				FriendCircleTimeout=0
				MyState=IDLE_ST
				if TraceAIEnabled ~= 0 then TraceAI("giving up on cross step 5") end	
			end
			return
		end
	end
end

-------------------
--Command State Process
-------------------

function	OnMOVE_CMD_ST ()

	if TraceAIEnabled ~= 0 then TraceAI ("OnMOVE_CMD_ST") end
	if GetDistanceAPR(OwnerID,MyMoveX,MyMoveY) > 15 then
		if TraceAIEnabled ~= 0 then TraceAI("OnMOVE_CMD_ST -> IDLE_ST: Attempt to move to location off screen") end
		logappend("AAI_ERROR","We were in MOVE_CMD_ST trying to move to "..formatpos(MyMoveX,MyMoveY).." while owner standing at "..formatpos(GetV(V_POSITION,OwnerID)))
		MyState=IDLE_ST
		return OnIDLE_ST()
	end
	local x, y = GetV (V_POSITION,MyID)
	if (x == MyMoveX and y == MyMoveY) then	
		StickyX,StickyY=0,0
		if (MoveSticky ~= 0) then
			if (ReturnToMoveHold==0) then
				ReturnToMoveHold = 1
				StickyX,StickyY=x,y
			else 
				ReturnToMoveHold = 0
			end
		end
		if TraceAIEnabled ~= 0 then TraceAI("OnMOVE_CMD_ST -> IDLE_ST: Arrived at Destination "..formatpos(x,y)) end
		MyState=IDLE_ST
		return OnIDLE_ST()
	elseif GetV(V_MOTION,MyID) == MOTION_STAND or MyDestX~=MyMoveX or MyDestY~=MyMoveY then
		MyDestX,MyDestY=MyMoveX,MyMoveY
		Move(MyID,MyDestX,MyDestY)
	end
end

-- Legacy helpers from the stock AI, still used by the PATROL/HOLD/ATTACK_AREA command states.
function GetOwnerEnemy(myid)
	for i,v in ipairs(GetActors()) do
		if v ~= OwnerID and v ~= myid and IsMonster(v)==1 and GetV(V_TARGET,v)==OwnerID and GetTact(TACT_BASIC,v) > TACT_IGNORE then
			return v
		end
	end
	return 0
end

function GetMyEnemy(myid)
	for i,v in ipairs(GetActors()) do
		if v ~= OwnerID and v ~= myid and IsMonster(v)==1 and GetV(V_TARGET,v)==myid and GetTact(TACT_BASIC,v) > TACT_IGNORE then
			return v
		end
	end
	return 0
end

function OnATTACK_AREA_CMD_ST ()

	if TraceAIEnabled ~= 0 then TraceAI ("OnATTACK_AREA_CMD_ST") end

	local	object = GetOwnerEnemy (MyID)
	if (object == 0) then							
		object = GetMyEnemy (MyID) 
	end

	if (object ~= 0) then							-- MYOWNER_ATTACKED_IN or ATTACKED_IN
		MyState = CHASE_ST
		MyEnemy = object
		return
	end

	local x , y = GetV (V_POSITION,MyID)
	if (x == MyDestX and y == MyDestY) then			-- DESTARRIVED_IN
			MyState = IDLE_ST
	end

end




function OnPATROL_CMD_ST ()

	if TraceAIEnabled ~= 0 then TraceAI ("OnPATROL_CMD_ST") end

	local	object = GetOwnerEnemy (MyID)
	if (object == 0) then							
		object = GetMyEnemy (MyID) 
	end

	if (object ~= 0) then							-- MYOWNER_ATTACKED_IN or ATTACKED_IN
		MyState = CHASE_ST
		MyEnemy = object
		if TraceAIEnabled ~= 0 then TraceAI ("PATROL_CMD_ST -> CHASE_ST : ATTACKED_IN") end
		return
	end

	local x , y = GetV (V_POSITION,MyID)
	if (x == MyDestX and y == MyDestY) then			-- DESTARRIVED_IN
		MyDestX = MyPatrolX
		MyDestY = MyPatrolY
		MyPatrolX = x
		MyPatrolY = y
		Move (MyID,MyDestX,MyDestY)
	end

end


-----------------------------------------------------------------------
--IF ANYONE READING MY CODE HAS A FUCK'S CLUE WHAT THE HOLD COMMAND IS
--OR WHAT IN THE DEVIL IT'S PURPOSE IS, PLEASE ENLIGHTEN ME! -Azzy 
----------------------------------------------------------------------

function OnHOLD_CMD_ST () 

	if TraceAIEnabled ~= 0 then TraceAI ("OnHOLD_CMD_ST") end
	logappend("AAI_ERROR","We're in HOLD_CMD_ST - where did hold cmd come from?")
	if (MyEnemy ~= 0) then
		local d = GetDistanceA(MyEnemy,MyID)
		if (d ~= -1 and d <= GetV(V_ATTACKRANGE,MyID)) then
				Attack (MyID,MyEnemy)
		else
			MyEnemy = 0
			EnemyPosX = {0,0,0,0,0,0,0,0,0,0}
			EnemyPosY = {0,0,0,0,0,0,0,0,0,0}
		end
		return
	end


	local	object = GetOwnerEnemy (MyID)
	if (object == 0) then							
		object = GetMyEnemy (MyID)
		if (object == 0) then						
			return
		end
	end

	MyEnemy = object

end




function OnSKILL_OBJECT_CMD_ST ()
	if IsInAttackSight(MyID,MyEnemy,MySkill,MySkillLevel) then
		DoSkill(MySkill,MySkillLevel,MyEnemy)
		if TraceAIEnabled ~= 0 then TraceAI("SKILL_OBJECT_CMD_ST --> IDLE_ST - skill used") end
		MyState=IDLE_ST
		MyDestX,MyDestY,MyEnemy,MySkill,MySkillLevel=0,0,0,0,0
		return
	elseif IsOutOfSight(MyID,MyEnemy) then
		if TraceAIEnabled ~= 0 then TraceAI("SKILL_OBJECT_CMD_ST --> IDLE_ST - target off screen") end
		MyState=IDLE_ST
		MyDestX,MyDestY,MyEnemy,MySkill,MySkillLevel=0,0,0,0,0
	elseif SkillObjectCMDTimeout>SkillObjectCMDLimit then
		if TraceAIEnabled ~= 0 then TraceAI("SKILL_OBJECT_CMD_ST --> IDLE_ST - Couldn't get into range to use skill "..MySkill.." on "..MyEnemy) end
		MyState=IDLE_ST
		MyDestX,MyDestY,MyEnemy,MySkill,MySkillLevel=0,0,0,0,0
		return OnIDLE_ST()
	else
		x,y= GetStandPoint(MyID,MyEnemy,MySkill,MySkillLevel,alt)
		if x < 10 and y < 10 then
			local ex,ey=GetV(V_POSITION,MyEnemy)
			local hx,hy=GetV(V_POSITION,MyID)
			local ox,oy=GetV(V_POSITION,OwnerID)
			logappend("AAI_ERROR","Anomalous move in progress: h "..formatpos(hx,hy).." "..FormatMotion(GetV(V_MOTION,MyID)).." e "..formatpos(ex,ey).." "..FormatMotion(GetV(V_MOTION,MyEnemy)).." o "..formatpos(ox,oy).." "..FormatMotion(GetV(V_MOTION,OwnerID)).." dest "..formatpos(x,y))
		end
		Move(MyID,x,y)
		SkillObjectCMDTimeout=SkillObjectCMDTimeout+1
		return
	end
	
	
end




function OnSKILL_AREA_CMD_ST ()

	if TraceAIEnabled ~= 0 then TraceAI ("OnSKILL_AREA_CMD_ST") end

	local x , y = GetV (V_POSITION,MyID)
	if (GetDistance(x,y,MyDestX,MyDestY) <= AttackRange(MyID,MySkill,MySkillLevel)) then	-- DESTARRIVED_IN
		DoSkill(MySkill,MySkillLevel,0,nil,MyDestX,MyDestY)
		MyState = IDLE_ST
		MySkill = 0
	else
		targetx,targety=Closest(MyID,MyDestX,MyDestY,AttackRange(MyID,MySkill,MySkillLevel))
		if TraceAIEnabled ~= 0 then TraceAI("Moving to "..formatpos(targetx,targety).." from "..formatpos(x,y)) end
		if GetDistanceAPR(OwnerID,targetx,targety) > GetMoveBounds() then
			MyState = IDLE_ST
			MySkill = 0
			if TraceAIEnabled ~= 0 then TraceAI("OnSKILL_AREA_CMD_ST -> IDLE_ST Target out of range") end
		else
			Move (MyID,targetx,targety)
		end
	end

end







function OnFOLLOW_CMD_ST ()
	if TraceAIEnabled ~= 0 then TraceAI ("OnFOLLOW_CMD_ST") end
	local d = GetDistanceA (OwnerID,MyID)
	if ( d > FollowStayBack) then
		BetterMoveToOwner (MyID,FollowStayBack)
		return
	end
	-- Start the friending process
	if (StandbyFriending == 1) then
		local actors = GetActors()
		for i,v in ipairs(actors) do
			if (IsMonster(v)~=1 and GetV(V_MOTION,OwnerID)==MOTION_SIT) then
				if TraceAIEnabled ~= 0 then TraceAI("Friend list modification") end
				if (IsToRight(OwnerID,v)==1) then
					if (MyFriends[v]==nil) then
						MyFriends[v] = 1
						UpdateFriends()
						MyState=FRIEND_CIRCLE_ST
						ReturnToState=FOLLOW_CMD_ST
						NewFriendX,NewFriendY=GetV(V_POSITION,v)
					end
				elseif (IsToRight(v,OwnerID)==1) then
					if (MyFriends[v]~=nil) then
						MyFriends[v] = nil
						UpdateFriends()
						MyState=FRIEND_CROSS_ST
						ReturnToState=FOLLOW_CMD_ST
						NewFriendX,NewFriendY=GetV(V_POSITION,v)
					end
				end
			end
		end
	end
	-- Okay, that's done. 
	if (DefendStandby == 1 and SuperPassive~=1) then
		local	object = SelectEnemy(GetFriendTargets())
		if (object ~= 0) then							-- MYOWNER_ATTACKED_IN
			MyState = CHASE_ST
			MyEnemy = object
			if TraceAIEnabled ~= 0 then TraceAI ("FOLLOW_CMD_ST -> CHASE_ST : MYOWNER_ATTACKED_IN") end
			if (FastChangeCount < FastChangeLimit and FastChange_I2C ==1) then
				OnCHASE_ST()
			end
			return 
		end
		object = SelectEnemy(GetEnemyList(MyID,0))
		if (object ~= 0) then							-- ATTACKED_IN
			MyState = CHASE_ST
			MyEnemy = object
			if TraceAIEnabled ~= 0 then TraceAI ("FOLLOW_CMD_ST -> CHASE_ST : ATTACKED_IN ") end
			if (FastChangeCount < FastChangeLimit and FastChange_I2C ==1) then
				OnCHASE_ST()
			end
			return
		end
	end
end


--#####################################
--### Targeting Routines start here ###
--#####################################
--[[
targets[actorid]=

MotionClass
-1 = Dead
0  = Stand
1  = Moving
2  = Flinch
3  = Attacking
4  = Skilling
5  = Casting
6  = Other

TargetClass
-2  = Non-friend player
-1  = Monster
0  = None
1  = Self
2  = Friend/Owner
]]--]]

-- Targets of friends (the owner included) that are attacking a monster. Built once per AI() call
-- from the actor list (see "Friend targets for this tick" in AI()), so this does not walk every
-- actor again.
function GetFriendTargets()
	return FriendTargets
end
-- aggro arguments
-- 2 = snipe
-- 1 = aggro
-- 0 = nonaggro
-- -1 = tank
-- -2 = rescue


function	GetEnemyList (myid,aggro)
	local owner  = OwnerID
	local enemys = {}
	local sskill,slevel,oskill,olevel,mskill,mlevel
	if aggro==2 then
		sskill,slevel=GetSAtkSkill(MyID)
		oskill,olevel=GetAtkSkill(MyID)
		mskill,mlevel=GetMinionSkill(MyID)
	end
	if TraceAIEnabled ~= 0 then TraceAI("GetEnemyList with aggro "..aggro) end
	local aggrocount -- computed on first use; GetAggroCount() walks every target
	for k,v in pairs(Targets) do
		local tact = GetTact(TACT_BASIC,k)
		-- ignored targets never reach a clause that reads casttact, so skip that lookup there
		local casttact
		if tact ~= TACT_IGNORE then
			casttact=GetTact(TACT_CAST,k)
		end
		if tact==TACT_TANKMOB then
			if aggrocount==nil then
				aggrocount=GetAggroCount()
			end
			if aggrocount > AutoMobCount then
				tact = TACT_ATTACK_M
			else
				tact = TACT_TANK
			end
		end
		--TraceAI("Target"..k.." tact:"..tact.." Motion"..v[1].." TClass"..v[2])
		if (0 < tact and (tact < 5 or tact >9) and aggro==1 and (DoNotAttackMoving ~=1 or v[1]~=1) and (tact ~= 14 or AttackLastFullSP==0 or SPPercent(MyID)==100)) or  (tact > 9 and tact < 13 and aggro == 2 and k~=MyEnemy) or  (v[2]>0 and tact>0 and (tact~=9 or v[2]==1) and (v[1]==3 or casttact >= CAST_REACT) and aggro~=2 and (aggro > -1 or (aggro==-2 and IsRescueTarget(k)==1))) or (tact == -1 and aggro==-1 and v[2]~=1) then
			--TraceAI("Tactics say to attack:"..k)
			if (IsNotKS(myid,k)==1 and v[1] > -1) then
				--TraceAI("Is alive and not a KS")
				if aggro == 0 or (aggro~=2 and v[2]>0) then 
					if (GetMoveBounds() >= GetDistanceRect(owner,k)) then
						--TraceAI("Adding to target list: "..k)
						local r={v[1],v[2],tact,casttact}
						enemys[k] = r
					--else 
					--	tempx,tempy=GetV(V_POSITION,owner)
					--	targx,targy=GetV(V_POSITION,k)
					--	TraceAI("target ignored "..k.." mypos "..tempx..","..tempy.." enemy "..targx..","..targy.." bounds "..GetMoveBounds().."dist "..GetDistanceRect(owner,k))
					end
				elseif aggro~=2 then
					if (GetAggroDist() >= GetDistanceA(owner,k)) then
						if TraceAIEnabled ~= 0 then TraceAI("Adding to target list: "..k) end
						local r={v[1],v[2],tact,casttact}
						enemys[k] = r
					end
				else -- Sniping - so we need to check range on skill, instead of aggrodist
					local dist = GetDistanceA(MyID,k)
					local tact_skill_class=GetTact(TACT_SKILLCLASS,k)
					if tact_skill_class==CLASS_MINION and mskill~=0 then
						if dist <= GetSkillInfo(mskill,2,mlevel) then
							local r={v[1],v[2],tact,casttact}
							enemys[k] = r
						end
					elseif sskill~=0 and tact_skill_class~=CLASS_OLD then
						if dist <= GetSkillInfo(sskill,2,slevel) then
							local r={v[1],v[2],tact,casttact}
							enemys[k] = r
						end
					elseif oskill~=0 and tact_skill_class~=CLASS_S then
						if dist <= GetSkillInfo(oskill,2,olevel) then
							local r={v[1],v[2],tact,casttact}
							enemys[k] = r
						end
					end
				end
			end
		end
	end
	return enemys
end

-- format of return
-- enemys[n][1] = Motion Class
-- enemys[n][2] = Target Class
-- enemys[n][3] = tact
-- enemys[n][4] = casttact

function SelectEnemy(enemys,curenemy)
	if curenemy == nil and next(enemys) == nil then
		return 0
	end
	local min_priority=-1
	local priority
	local min_dis = 100
	local dis
	--local min_aggro = -1
	--local aggro = 0
	local result=0
	local max_reachable=1
	--local min_mobcount=1
	--local mobcount=0
	-- TargetPriority=1: plants go last, and among equal priorities targets that attack us or a friend
	-- come first, then ones our skills can hurt, then the biggest AoE cluster, then the closest.
	local smart = TargetPriority == 1
	local ctx, cluster
	local min_top, min_fine = 0, 0
	if smart then
		ctx = GetTargetPriorityContext()
		cluster = ctx.aoe and GetTargetClusterWeights() or {}
		-- the cluster table is shared by every SelectEnemy call in this tick; a curenemy outside
		-- Targets (an opportunistic target being left) is not in it yet
		if ctx.aoe ~= nil and curenemy ~= nil and cluster[curenemy] == nil then
			local extra = AoEClusterWeights(ctx.aoe, {curenemy})
			cluster[curenemy] = extra[curenemy]
		end
	end
	local function topRank(id)
		if smart and IsPlantMob(id) then
			return 0
		end
		return 1
	end
	local function fineRank(id, isAggro)
		if not smart then
			return 0
		end
		local fit = TargetImmuneToSkills(ctx, id) and 0 or 1
		return isAggro * 1000000 + fit * 10000 + math.min(cluster[id] or 0, 9999)
	end
	if curenemy~=nil then -- it's an opportunistic attack
		local dist = GetDistanceA(MyID,curenemy)
		local aggrotemp=0
		if IsFriendOrSelf(GetV(V_TARGET,curenemy)) ==1 then
			aggrotemp=1
		end
		min_priority=convpriority(GetTact(TACT_BASIC,curenemy),aggrotemp)
		min_top=topRank(curenemy)
		min_fine=fineRank(curenemy,aggrotemp)
		if dist < 3 then 
			return curenemy
		else
			min_dis = dist - 3
		end
	end
	for k,v in pairs(enemys) do
		local basepriority = v[3] -- basic tact
		local aggro
		if v[2]>0 and (v[1]==3 or v[4]>=CAST_REACT) then
			aggro=1
		else
			aggro=0
		end
		priority=convpriority(basepriority,aggro)
		local top=topRank(k)
		local fine=fineRank(k,aggro)
		--TraceAI(k.." "..basepriority.." "..priority)
		--elseif ((priority==2 or priority==5) and (v[1]==3 or v[4]>=CAST_REACT)) then
		--	aggro=-1
		--elseif then	
		--aggro = 1
		--else
		--	aggro=0
		--end
		local dis = GetDistanceA (MyID,k)
		local unreachable=Unreachable[k]
		if unreachable == nil then
			unreachable=0
		end
		
		--TraceAI(priority.."/"..min_priority.." "..dis.."/"..min_dis.." "..unreachable.."/"..max_reachable)
		if (unreachable <= max_reachable) then
			--if (aggro >= min_aggro) then
				if (top > min_top or (top==min_top and (priority > min_priority or (priority==min_priority and (fine > min_fine or (fine==min_fine and dis < min_dis)))))) then
					--if (dis < min_dis) then
						result = k
						min_dis = dis
						min_priority=priority
						min_top=top
						min_fine=fine
						--min_aggro=aggro
						max_reachable=unreachable
					--end
				end
			--end
		end
	end
	if max_reachable==1 then
		AllTargetUnreachable=1
	else 
		AllTargetUnreachable=0
	end
	--TraceAI("SelectEnemy returning target "..result)
	return result
end
function convpriority(base,agr)
	local priority
	if base > 9 and base < 13 then --Snipe modes are to be treated as attack
		base = base-8
	end
	if base == 13 then
		if agr == 1 then
			base = 7
		else 
			base = 2
		end
	end
	if base == 14 then
		base= 1
	end
	if base>6 and agr==1 then
		priority=base
	elseif base==4 or base==3 or base==15 then
		priority=base+1
		if agr==0 then 
			priority=priority-2
		end
	elseif (base==5 and agr==1) then 
		return 2
	elseif base==2 then
		return 1
	else
		return 0
	end
	return priority
end

--####################################################
--### DoIdleTasks - stuff done in any "idle" state ###
--### like buffs and command processing            ###
--####################################################

function DoIdleTasks()
	local cmd = List.popleft(ResCmdList)
	if (cmd ~= nil) then		
		ProcessCommand (cmd)	-- ¿¹¾à ¸í·É¾î Ã³¸® 
		return 
	end
	if OnIdleTasks()==1 then
		return
	end
	if UseAutoHeal==2 then
		if DoHealingTasks(MyID)==1 then
			return
		end
	end
	if DoAutoBuffs(1) ~=1 then
		return
	end
	if (UseSacrificeOwner == 1 and SacrificeTimeout ~=-1) then
		if (GetTick() > SacrificeTimeout) then
			local skill,level= GetSacrificeSkill(MyID)
			if (skill <= 0) then
				SacrificeTimeout = -1
			elseif (GetSkillInfo(skill,3,level) <= GetV(V_SP,MyID)) then
				DoSkill(skill,level,OwnerID,7)
				SacrificeTimeout = GetTick() + GetSkillInfo(skill,8,level) -- this will recast it before it drops, because the countdown starts at the start of the cast time, but duration counts down from end of cast time.
				return
			end
		end
	end
	if (GetV(V_MOTION,OwnerID)==MOTION_SIT and MyState~=REST_ST and DoNotUseRest~=1) then
		MyState=REST_ST
		if TraceAIEnabled ~= 0 then TraceAI("DoIdleTasks - Owner sitting, MyState -> REST_ST") end
		return
	end
	return 1
end

function DoAutoBuffs(buffmode)
	if GetTick() < AutoSkillTimeout then
		return 1
	end
	if buffmode==2 then -- Berserk mode only buffs
		if BerserkMode~=1 then
			return 1
		end
	end
	if TraceAIEnabled ~= 0 then TraceAI("DoAutoBuffs"..buffmode) end
	if (UseProvokeOwner == buffmode and ProvokeOwnerTimeout ~=-1) then
		if (GetTick() > ProvokeOwnerTimeout) then
			local skill,level= GetProvokeSkill(MyID)
			if skill > 0 then level = GetAutoBuffLevel(skill, level, OwnerID) end
			if (skill <= 0) then
				ProvokeOwnerTimeout = -1
			elseif level == 0 then
				-- Waiting for the next learned-level retry.
			elseif (GetSkillInfo(skill,3,level) <= GetV(V_SP,MyID)) then
				MyBuffSPCosts["ProvokeOwner"]=GetSkillInfo(skill,3,level)
				if MyASAPBuffs[3]==skill and buffmode==3 then
					ProvokeOwnerTimeout = GetTick()+20000 --We're stuck in an ASAP loop!
					logappend("AAI_ERROR","ASAP buff attempt canceled, we were just trying to do this and it didnt work, delaying 20 seconds "..FormatSkill(skill,level))
				else
					MyPState = MyState
					MyState = PROVOKE_ST
					MyPEnemy = OwnerID
					MyPSkill = skill
					MyPSkillLevel = level
					MyPMode = 9
					if TraceAIEnabled ~= 0 then TraceAI(MyState.." --> PROVOKE_ST to use "..FormatSkill(skill,level)) end
					return OnPROVOKE_ST()
				end
			end
		end
	end
	if OffensiveOwnerTimeout ~=-1 then
		if TraceAIEnabled ~= 0 then TraceAI("offensive owner ~= -1") end
		if (GetTick() > OffensiveOwnerTimeout) then
			local skill,level,opt = GetOffensiveOwnerSkill(MyID)
			if skill > 0 then level = GetAutoBuffLevel(skill, level, OwnerID) end
			if TraceAIEnabled ~= 0 then TraceAI("timeout ok "..opt.." "..FormatSkill(skill,level).." "..buffmode) end
			if (skill <= 0) then
				OffensiveOwnerTimeout = -1
			elseif level==0 or opt~=buffmode then
				-- skill in cooldown
			elseif (GetSkillInfo(skill,3,level) <= GetV(V_SP,MyID)) then
				MyBuffSPCosts["OffensiveOwner"]=GetSkillInfo(skill,3,level)
				if MyASAPBuffs[3]==skill and buffmode==3 then
					OffensiveOwnerTimeout = GetTick()+20000 --We're stuck in an ASAP loop!
					logappend("AAI_ERROR","ASAP buff attempt canceled, we were just trying to do this and it didnt work, delaying 20 seconds "..FormatSkill(skill,level))
				else
					MyPState = MyState
					MyState = PROVOKE_ST
					MyPEnemy = OwnerID
					MyPSkill = skill
					MyPSkillLevel = level
					MyPMode = 11
					if TraceAIEnabled ~= 0 then TraceAI(MyState.." --> PROVOKE_ST to use "..FormatSkill(skill,level)) end
					return OnPROVOKE_ST()
				end
			end
		end
	end
	if DefensiveOwnerTimeout ~=-1 then
		if TraceAIEnabled ~= 0 then TraceAI("defensive owner ~= -1") end
		if (GetTick() > DefensiveOwnerTimeout)  and (DefensiveBuffOwnerMobbed==0 or (DefensiveBuffOwnerMobbed <= GetAggroCount(OwnerID) and HPPercent(OwnerID) < DefensiveBuffOwnerHP)) then
			local skill,level,opt = GetDefensiveOwnerSkill(MyID)
			if skill > 0 then level = GetAutoBuffLevel(skill, level, OwnerID) end
			if TraceAIEnabled ~= 0 then TraceAI("timeout ok "..opt.." "..FormatSkill(skill,level).." "..buffmode) end
			if (skill <= 0) then
				DefensiveOwnerTimeout = -1
			elseif level==0 or opt~=buffmode then
				-- skill in cooldown
			elseif (GetSkillInfo(skill,3,level) <= GetV(V_SP,MyID)) then
				MyBuffSPCosts["DefensiveOwner"]=GetSkillInfo(skill,3,level)
				if MyASAPBuffs[3]==skill and buffmode==3 then
					DefensiveOwnerTimeout = GetTick()+20000 --We're stuck in an ASAP loop!
					logappend("AAI_ERROR","ASAP buff attempt canceled, we were just trying to do this and it didnt work, delaying 20 seconds "..FormatSkill(skill,level))
				else
					MyPState = MyState
					MyState = PROVOKE_ST
					MyPEnemy = OwnerID
					MyPSkill = skill
					MyPSkillLevel = level
					MyPMode = 12
					if TraceAIEnabled ~= 0 then TraceAI(MyState.." --> PROVOKE_ST to use "..FormatSkill(skill,level)) end
					return OnPROVOKE_ST()
				end
			end
		end
	end
	if OtherOwnerTimeout ~=-1 then
		if TraceAIEnabled ~= 0 then TraceAI("other owner ~= -1 "..GetTick().." "..OtherOwnerTimeout) end
		if (GetTick() > OtherOwnerTimeout) then
			local skill,level,opt = GetOtherOwnerSkill(MyID)
			if skill > 0 then level = GetAutoBuffLevel(skill, level, OwnerID) end
			if TraceAIEnabled ~= 0 then TraceAI("timeout ok "..opt.." "..FormatSkill(skill,level).." "..buffmode) end
			if (skill <= 0) then
				OtherOwnerTimeout = -1
			elseif level==0 or opt~=buffmode then
				-- skill in cooldown
			elseif (GetSkillInfo(skill,3,level) <= GetV(V_SP,MyID)) then
				MyBuffSPCosts["OtherOwner"]=GetSkillInfo(skill,3,level)
				if MyASAPBuffs[3]==skill and buffmode==3 then
					OtherOwnerTimeout = GetTick()+20000 --We're stuck in an ASAP loop!
					logappend("AAI_ERROR","ASAP buff attempt canceled, we were just trying to do this and it didnt work, delaying 20 seconds "..FormatSkill(skill,level))
				else
					MyPState = MyState
					MyState = PROVOKE_ST
					MyPEnemy = OwnerID
					MyPSkill = skill
					MyPSkillLevel = level
					MyPMode = 13
					if TraceAIEnabled ~= 0 then TraceAI(MyState.." --> PROVOKE_ST to use "..FormatSkill(skill,level)) end
					return OnPROVOKE_ST()
				end
			end
		end
	end
	
	if (UseProvokeSelf == buffmode and ProvokeSelfTimeout ~=-1) then
		if (GetTick() > ProvokeSelfTimeout) then
			local skill,level = GetProvokeSkill(MyID)
			if skill > 0 then level = GetAutoBuffLevel(skill, level, MyID) end
			if (skill <= 0) then
				ProvokeSelfTimeout = -1
			elseif level == 0 then
				-- Waiting for the next learned-level retry.
			elseif (GetSkillInfo(skill,3,level) <= GetV(V_SP,MyID)) then
				--MyState=PROVOKE_ST
				--OnPROVOKE_ST()
				--return
				local castlvl = DoSkill(skill,level,MyID) or 0
				if castlvl > 0 then
					ProvokeSelfTimeout = GetTick()+GetSkillInfo(skill,8,castlvl)
					return
				end
			end
		end
	end
	if (UseOffensiveBuff == buffmode and QuickenTimeout ~=-1) then
		if (GetTick() > QuickenTimeout) then
			local skill,level = GetQuickenSkill(MyID)
			if skill > 0 then level = GetAutoBuffLevel(skill, level, MyID) end
			if (skill<=0) then
				QuickenTimeout = -1
			elseif level==0 then
				 -- skill in cooldown
			else
				if (GetSkillInfo(skill,3,level) <= GetV(V_SP,MyID)) then
					local castlvl = DoSkill(skill,level,MyID,2) or 0
					if castlvl > 0 then
						QuickenTimeout = AutoSkillCastTimeout + GetSkillInfo(skill,8,castlvl)
						UpdateTimeoutFile()
						return
					end
				end
			end
		end
	end
	
	if (UseDefensiveBuff == buffmode and GuardTimeout ~=-1) then
		if (GetTick() > GuardTimeout) then
			local skill,level = GetGuardSkill(MyID)
			if skill > 0 then level = GetAutoBuffLevel(skill, level, MyID) end
			if (skill <= 0) then
				GuardTimeout = -1
			elseif level==0 then
				-- skill in cooldown
			elseif skill==HAMI_DEFENCE and UseSmartBulwark ==1  then
				local spreq=MyBuffSPCost+GetSkillInfo(skill,3,level)
				if UseOffensiveBuff ~=0 and QuickenTimeout~=-1 then
					spreq=spreq+120
				end
				if spreq <= GetV(V_SP,MyID) then
					local castlvl = DoSkill(skill,level,MyID,1) or 0
					if castlvl > 0 then
						GuardTimeout = AutoSkillCastTimeout + GetSkillInfo(skill,8,castlvl)
						UpdateTimeoutFile()
					end
				end
			elseif (GetSkillInfo(skill,3,level) <= GetV(V_SP,MyID)) then
				local castlvl = DoSkill(skill,level,MyID,1) or 0
				if castlvl > 0 then
					GuardTimeout = AutoSkillCastTimeout + GetSkillInfo(skill,8,castlvl)
					UpdateTimeoutFile()
					return
				end
			end
		end
	end
	if SOffensiveTimeout ~=-1 then
		if (GetTick() > SOffensiveTimeout) then
			local skill,level,opt = GetSOffensiveSkill(MyID)
			if skill > 0 then level = GetAutoBuffLevel(skill, level, MyID) end
			if (skill <= 0) then
				SOffensiveTimeout = -1
			elseif level==0 or opt~=buffmode then
				-- skill in cooldown
			elseif (GetSkillInfo(skill,3,level) <= GetV(V_SP,MyID)) then
				MyBuffSPCosts["SOffensive"]=GetSkillInfo(skill,3,level)
				-- DoSkill may lower the level to the learned one; time the buff by what was cast
				local castlvl = DoSkill(skill,level,MyID,4) or 0
				if castlvl > 0 then
					SOffensiveTimeout = AutoSkillCastTimeout + GetSkillInfo(skill,8,castlvl)
					UpdateTimeoutFile()
					return
				end
			end
		end
	end
	if SDefensiveTimeout ~=-1 then
		if TraceAIEnabled ~= 0 then TraceAI("sdefensive ~= -1") end
		if (GetTick() > SDefensiveTimeout) then
			local skill,level,opt = GetSDefensiveSkill(MyID)
			if skill > 0 then level = GetAutoBuffLevel(skill, level, MyID) end
			if TraceAIEnabled ~= 0 then TraceAI("timeout ok "..opt.." "..FormatSkill(skill,level).." "..buffmode) end
			if (skill <= 0) then
				SDefensiveTimeout = -1
			elseif level==0 or opt~=buffmode then
				-- skill in cooldown
			elseif (GetSkillInfo(skill,3,level) <= GetV(V_SP,MyID)) then
				MyBuffSPCosts["SDefensive"]=GetSkillInfo(skill,3,level)
				local castlvl = DoSkill(skill,level,MyID,5) or 0
				if castlvl > 0 then
					SDefensiveTimeout = AutoSkillCastTimeout + GetSkillInfo(skill,8,castlvl)
					UpdateTimeoutFile()
					return
				end
			end
		end
	end
	if SOwnerBuffTimeout ~=-1 then
		if (GetTick() > SOwnerBuffTimeout) then
			local skill,level,opt = GetSOwnerBuffSkill(MyID)
			if skill > 0 then level = GetAutoBuffLevel(skill, level, MyID) end
			if (skill <= 0) then
				SOwnerBuffTimeout = -1
			elseif level==0 or opt ~=buffmode then
				-- do nothing, skill in cooldown
			elseif (GetSkillInfo(skill,3,level) <= GetV(V_SP,MyID)) then
				MyBuffSPCosts["SOwnerBuff"]=GetSkillInfo(skill,3,level)
				local castlvl = DoSkill(skill,level,MyID,6) or 0
				if castlvl > 0 then
					SOwnerBuffTimeout = AutoSkillCastTimeout + GetSkillInfo(skill,8,castlvl)
					UpdateTimeoutFile()
					return
				end
			end
		end
	end
	if SOwner2ndBuffTimeout ~=-1 then
		if (GetTick() > SOwner2ndBuffTimeout) then
			local skill,level,opt = GetSOwner2ndBuffSkill(MyID)
			if skill > 0 then level = GetAutoBuffLevel(skill, level, MyID) end
			if (skill <= 0) then
				SOwner2ndBuffTimeout = -1
			elseif level==0 or opt ~=buffmode then
				-- do nothing, skill in cooldown
			elseif (GetSkillInfo(skill,3,level) <= GetV(V_SP,MyID)) then
				MyBuffSPCosts["SOwnerBuff"]=GetSkillInfo(skill,3,level)
				local castlvl = DoSkill(skill,level,MyID,6) or 0
				if castlvl > 0 then
					SOwner2ndBuffTimeout = AutoSkillCastTimeout + GetSkillInfo(skill,8,castlvl)
					UpdateTimeoutFile()
					return
				end
			end
		end
	end
	if UseBayeriSteinWand == buffmode and SteinWandTimeout~=-1 then
		if GetTick() > SteinWandTimeout and IsSkillReady(MH_STEINWAND) then
			if MyHomunType~=BAYERI then
				SteinWandTimeout=-1
			else
				local level = GetAutoBuffLevel(MH_STEINWAND, BayeriSteinWandLevel, MyID)
				if ((GetAggroCount(MyID) >= UseSteinWandSelfMob and UseSteinWandSelfMob~=0) or (GetAggroCount(OwnerID) >= UseSteinWandOwnerMob and UseSteinWandOwnerMob~=0))
					and level > 0 and GetSkillInfo(MH_STEINWAND,3,level) <= GetV(V_SP,MyID) then
					local castlvl = DoSkill(MH_STEINWAND,level,MyID,10) or 0
					if castlvl > 0 then
						-- the wall breaks after 4+lv hits; use its actual level's reuse delay.
						SteinWandTimeout=AutoSkillCastTimeout+GetSkillInfo(MH_STEINWAND,9,castlvl)
						return
					end
				end
			end
		end
	end
	if (UseAutoMag == buffmode and MagTimeout ~=-1) then
		if (GetTick() > MagTimeout) then
			local reportedMercType = GetV(V_MERTYPE,MyID)
			local profileMagnificatLevel = SkillList[MercType] and SkillList[MercType][MER_MAGNIFICAT]
			if (reportedMercType~=4 and profileMagnificatLevel==nil) then
				MagTimeout = -1
			elseif (40 <= GetV(V_SP,MyID) and (profileMagnificatLevel~=nil or level ~=0)) then
				if (DoSkill(MER_MAGNIFICAT,profileMagnificatLevel or 1,MyID,3) or 0) > 0 then
					MagTimeout = GetTick() + 34000
					UpdateTimeoutFile()
					return
				end
			end
		end
	end
	if SightTimeout ~=-1 then
		if TraceAIEnabled ~= 0 then TraceAI("tick:"..GetTick().."SightTimeout"..SightTimeout) end
		if (GetTick() > SightTimeout) then
			local skill,level,opt = GetSightOrAoE(MyID)
			if skill > 0 then level = GetAutoBuffLevel(skill, level, OwnerID) end
			if (skill <= 0) then
				SightTimeout = -1
			elseif level==0 or opt~=buffmode then
				-- skill in cooldown
			elseif (GetSkillInfo(skill,3,level) <= GetV(V_SP,MyID)) then
				MyBuffSPCosts["SightOrAoE"]=GetSkillInfo(skill,3,level)
				if IsHomun(MyID)==1 then
					if MyASAPBuffs[3]==skill and buffmode==3 then
						SightTimeout = GetTick()+20000 --We're stuck in an ASAP loop!
						logappend("AAI_ERROR","ASAP buff attempt canceled, we were just trying to do this and it didnt work, delaying 20 seconds "..FormatSkill(skill,level))
					else
						MyPState = MyState
						MyState = PROVOKE_ST
						MyPEnemy = OwnerID
						MyPSkill = skill
						MyPSkillLevel = level
						MyPMode = 7
						if TraceAIEnabled ~= 0 then TraceAI(MyState.." --> PROVOKE_ST: Using AoE skill as buff"..MyPState.." "..MyState.." "..MyPEnemy.." "..MyPSkill.." "..MyPSkillLevel) end
					return OnPROVOKE_ST()
				end				
				else
					local castlvl = DoSkill(skill,level,MyID,7) or 0
					if castlvl > 0 then
						SightTimeout = AutoSkillCastTimeout + GetSkillInfo(skill,8,castlvl)
						return
					end
				end
			end
		end
	end
	if PainkillerFriends ~=0 then
		local skill,level,opt = GetDefensiveOwnerSkill(MyID)
		opt = PainkillerFriends
		if skill <=0 then 
			--logappend("AAI_PKF","Painkiller friends disabled, don't have skill")
			PainkillerFriends=0
		elseif skill ~= MH_PAIN_KILLER then
			-- Goldene Tone only buffs the master, it can't be cast on friends
		elseif level==0 or opt~=buffmode then
			--logappend("AAI_PKF","not time to use it")
			-- skill in cooldown
		elseif (GetSkillInfo(skill,3,level) > GetV(V_SP,MyID)) then
			
			--logappend("AAI_PKF","No SP")
			-- no SP
		else
			if TraceAIEnabled ~= 0 then TraceAI("Painkiller Friends check") end
			
			--logappend("AAI_PKF","Painkiller friends check")
			for k,v in pairs(Players) do
				--logappend("AAI_PKF","Painkiller friend "..k)
				if MyFriends[k]==FRIEND or MyFriends[k]==PKFRIEND then
					--logappend("AAI_PKF","Painkiller friend "..k.."not a friend")
					if PKFriendsTimeout[k]~=nil then
						if PKFriendsTimeout[k] < GetTick() then
							MyPState = MyState
							MyState = PROVOKE_ST
							MyPEnemy = k
							MyPSkill = skill
							MyPSkillLevel = level
							MyPMode = k
							if TraceAIEnabled ~= 0 then TraceAI(MyState.." --> PROVOKE_ST to use "..FormatSkill(skill,level).." on friend "..k) end
							return OnPROVOKE_ST()
						end
					else 
						MyPState = MyState
						MyState = PROVOKE_ST
						MyPEnemy = k
						MyPSkill = skill
						MyPSkillLevel = level
						MyPMode = k
						if TraceAIEnabled ~= 0 then TraceAI(MyState.." --> PROVOKE_ST to use "..FormatSkill(skill,level)) end
						return OnPROVOKE_ST()
					end
				end
			end
		end
	end
	return OnAutoBuffs(buffmode)
end

function DoHealingTasks (myid) 
	local rhp=HPPercent(myid)
	local ohp=HPPercent(OwnerID)
	local skill,level=GetHealingSkill(myid)
	if skill<=0 then 
		UseAutoHeal=0
		return
	elseif level==0 or GetTick() < AutoSkillTimeout then
		return --skill in cooldown
	end
	if rhp < HealSelfHP then
		if skill==HVAN_CHAOTIC then
			if GetV(V_SP,myid) > GetSkillInfo(skill,3,level) then
				if TraceAIEnabled ~= 0 then TraceAI("Using self Healing skill "..FormatSkill(skill,level)) end
				if ohp < HealOwnerHP and MyState==IDLE_ST then
					DoSkill(skill,5,myid) 
				else
					DoSkill(skill,4,myid)
				end
				return 1
			else
				if TraceAIEnabled ~= 0 then TraceAI("Can't use self healing skill, no SP") end
			end
		end
	end
	if ohp < HealOwnerHP then
		if GetV(V_SP,myid) > GetSkillInfo(skill,3,level) then
			if TraceAIEnabled ~= 0 then TraceAI("Using Healing skill "..FormatSkill(skill,level)) end
			DoSkill(skill,level,OwnerID)
			return 1
		else
			if TraceAIEnabled ~= 0 then TraceAI("Can't use healing skill, no SP") end
			return
		end
	end
end

function UpdateTimeoutFile()
	NextTimeoutFileWrite = GetTick() + TIMEOUT_FILE_MIN_INTERVAL
	local ShouldStandbyx
	if StickyStandby==2 then
		ShouldStandbyx=ShouldStandby
	else
		ShouldStandbyx=0
	end
	local OutFile
	if IsHomun(MyID)==1 then
		OutFile=io.open(ConfigPath.."data/H_"..OwnerID.."Timeouts.lua","w")
	else
		OutFile=io.open(ConfigPath.."data/M_"..OwnerID.."Timeouts.lua","w")
	end
	if OutFile~=nil then
		-- A buff whose cast the watcher hasn't confirmed yet is saved as not cast: if the AI
		-- reloads before the result, it retries instead of waiting out the whole duration.
		-- The watcher saves again once the cast succeeds.
		local pending = 0
		if CastSkill ~= nil and CastSkill ~= 0 then
			pending = CastSkillMode or 0
		end
		local function conv(value, ...)
			for _, mode in ipairs({...}) do
				if pending == mode then
					return 0
				end
			end
			return TimeoutConv(value)
		end
		OutFile:write("MagTimeout="..TimeoutConv(MagTimeout).."\nSOffensiveTimeout="..conv(SOffensiveTimeout,4).."\nSDefensiveTimeout="..conv(SDefensiveTimeout,5).."\nSOwnerBuffTimeout="..conv(SOwnerBuffTimeout,6).."\nSOwner2ndBuffTimeout="..conv(SOwner2ndBuffTimeout,6).."\nGuardTimeout="..conv(GuardTimeout,1).."\nQuickenTimeout="..conv(QuickenTimeout,2).."\nOffensiveOwnerTimeout="..conv(OffensiveOwnerTimeout,11).."\nDefensiveOwnerTimeout="..conv(DefensiveOwnerTimeout,12).."\nOtherOwnerTimeout="..conv(OtherOwnerTimeout,13).."\nShouldStandby="..ShouldStandbyx.."\nRegenTick[1]="..RegenTick[1].."\nMySpheres="..MySpheres.."\nEleanorMode="..EleanorMode)
		OutFile:write("\nEleanorWasDead="..(EleanorWasDead or 0))
		local tick=GetTick()
		for skill,cooldown in pairs(AutoSkillCooldown) do
			if cooldown > tick then
				OutFile:write("\nAutoSkillCooldown["..skill.."]="..cooldown)
			end
		end
		OutFile:close()
	else
		if TraceAIEnabled ~= 0 then TraceAI("Failed to update timeout file") end
		logappend("AAI_ERROR","Failed to update timeout file for owner "..OwnerID)
	end
	return
end

-- For frequent, low-value updates (Eleanor's sphere estimate): any write made within the last
-- TIMEOUT_FILE_MIN_INTERVAL ms already saved the current values, so skip this one.
TIMEOUT_FILE_MIN_INTERVAL = 1000
NextTimeoutFileWrite = 0
function UpdateTimeoutFileThrottled()
	if GetTick() >= NextTimeoutFileWrite then
		UpdateTimeoutFile()
	end
end

function TimeoutConv(a)
	if a==-1 then
		return 0
	else
		return a
	end
end

function OnPROVOKE_ST()
	--local skill,level = GetProvokeSkill(MyID)
	if MyPSkillLevel==nil then
		logappend("AAI_ERROR","PSkillLevel is nil at start of OnPROVOKE_ST")
	end
	if MyPosX[1]==MyPosX[2] and MyPosY[1]==MyPosY[2] then
		SkillObjectCMDTimeout=SkillObjectCMDTimeout+1
	end
	local tx,ty=GetV(V_POSITION,MyPEnemy)
	if IsInAttackSight(MyID,MyPEnemy,MyPSkill,MyPSkillLevel) then
		
		local castlvl = DoSkill(MyPSkill,MyPSkillLevel,MyPEnemy,MyPMode) or 0
		-- PMode 7 = Sight / AoE-as-buff (Poison Mist, Lava Slide), 9 = Provoke on the owner,
		-- the same numbers FailSkillUse() uses
		-- A skipped request must not create a phantom buff lasting minutes.
		if castlvl > 0 then
			if MyPMode == 7 then
				SightTimeout = GetTick()+GetSkillInfo(MyPSkill,8,castlvl)
			elseif MyPMode== 9 then
				ProvokeOwnerTimeout = GetTick()+GetSkillInfo(MyPSkill,8,castlvl)
			elseif MyPMode== 11 then
				OffensiveOwnerTimeout = GetTick()+GetSkillInfo(MyPSkill,8,castlvl)
			elseif MyPMode== 12 then
				DefensiveOwnerTimeout = GetTick()+GetSkillInfo(MyPSkill,8,castlvl)
			elseif MyPMode== 13 then
				OtherOwnerTimeout = GetTick()+GetSkillInfo(MyPSkill,8,castlvl)
			elseif IsPlayer(MyPMode)==1 then -- painkiller-friends: PMode is the friend's id
				PKFriendsTimeout[MyPMode]=GetTick()+GetSkillInfo(MyPSkill,8,castlvl)
			end
			UpdateTimeoutFile()
		end
		MyState=MyPState
		if TraceAIEnabled ~= 0 then TraceAI("PROVOKE_ST -> IDLE_ST - Buff/AoE okay"..MyState) end
		MyDestX,MyDestY,MyPEnemy,MyPSkill,MyPState,MyPSkillLevel,MyPMode=0,0,0,0,0,0,0
		return
	elseif SkillObjectCMDTimeout>SkillObjectCMDLimit then
		if TraceAIEnabled ~= 0 then TraceAI("PROVOKE_ST -> IDLE_ST Couldn't get into range to provoke/AoE owner") end
		if (MyPMode==12) then
			DefensiveOwnerTimeout=GetTick()+20000
		elseif (MyPMode==9) then
			ProvokeOwnerTimeout=GetTick()+10000
		elseif (MyPMode==7) then
			SightTimeout=GetTick()+10000
		end
		if MyPState~=PROVOKE_ST then
			MyState=MyPState
		else
			MyState=0
		end
		SkillObjectCMDTimeout=0
		MyDestX,MyDestY,MyPEnemy,MyPSkill,MyPState,MyPSkillLevel,MyPMode=0,0,0,0,0,0,0
		return
	elseif SkillObjectCMDTimeout>(SkillObjectCMDLimit/2) then --We're having trouble getting to the place we want to in order to use this buff, so let's just try to move right to target
		range = AttackRange(MyID,MyPSkill,MyPSkillLevel)
		if range > 2 and MyPEnemy==OwnerID then
			if TraceAIEnabled ~= 0 then TraceAI("PROVOKE_ST -> PROVOKE_ST - Moving to owner from "..formatpos(MyPosX[1],MyPosY[1]).." targeting "..MyPEnemy.." at "..formatpos(tx,ty)) end
			MoveToOwner(MyID)
		else
			--local x,y=ClosestR(MyID,MyPEnemy,AttackRange(MyID,MyPSkill,MyPSkillLevel),math.random(2))
			local x,y=GetStandPoint(MyID,MyPEnemy,MyPSkill,MyPSkillLevel,1)
			if x==-1 then
				if TraceAIEnabled ~= 0 then TraceAI("PROVOKE_ST -> IDLE_ST target surrounded, no available cells!") end
				if MyPState~=PROVOKE_ST then
					MyState=MyPState
				else
					MyState=0
				end
				SkillObjectCMDTimeout=0
				MyDestX,MyDestY,MyPEnemy,MyPSkill,MyPState,MyPSkillLevel,MyPMode=0,0,0,0,0,0,0
			else
				if TraceAIEnabled ~= 0 then TraceAI("PROVOKE_ST -> PROVOKE_ST - Moving (alt=1) to "..formatpos(x,y).." from "..formatpos(MyPosX[1],MyPosY[1]).." targeting "..MyPEnemy.." at "..formatpos(tx,ty)) end
				Move(MyID,x,y)
			end
		end
		return
	else
		local x,y=GetStandPoint(MyID,MyPEnemy,MyPSkill,MyPSkillLevel,0)
		if x==-1 then
			if TraceAIEnabled ~= 0 then TraceAI("PROVOKE_ST -> IDLE_ST target surrounded, no available cells!") end
			if MyPState~=PROVOKE_ST then
				MyState=MyPState
			else
				MyState=0
			end
			SkillObjectCMDTimeout=0
			MyDestX,MyDestY,MyPEnemy,MyPSkill,MyPState,MyPSkillLevel,MyPMode=0,0,0,0,0,0,0
		else
			if TraceAIEnabled ~= 0 then TraceAI("PROVOKE_ST -> PROVOKE_ST - Moving to "..formatpos(x,y).." from "..formatpos(MyPosX[1],MyPosY[1]).." targeting "..MyPEnemy.." at "..formatpos(tx,ty)) end
			Move(MyID,x,y)
		end
		return
	end
end

function	OnIDLEWALK_ST ()
	if TraceAIEnabled ~= 0 then TraceAI ("OnIDLEWALK_ST") end
	ResetCounters()
	MyEnemy					= 0
	if SPPercent(MyID) < IdleWalkSP then
		MyState=IDLE_ST
		if TraceAIEnabled ~= 0 then TraceAI ("IDLEWALK_ST -> IDLE_ST : SP is below IdleWalkSP - switching to idle mode to regen SP") end
		return OnIDLE_ST()
	end
	if (DoIdleTasks()==nil) then
		return
	end
	--Targeting
	if SuperPassive~=1 then
		local	object = SelectEnemy(GetFriendTargets())
		if (object ~= 0) then							-- MYOWNER_ATTACKED_IN
			MyState = CHASE_ST
			MyEnemy = object
			if TraceAIEnabled ~= 0 then TraceAI ("IDLEWALK_ST -> CHASE_ST : MYOWNER_ATTACKED_IN") end
			if (FastChangeCount < FastChangeLimit and FastChange_I2C ==1) then
				OnCHASE_ST()
			end
			return 
		end
		local aggro
		if (HPPercent(MyID) > AggroHP and (SPPercent(MyID) > AggroSP or AggroSP==0) and (ShouldStandby == 0 or StickyStandby ==0)) then
			aggro=1
		else
			aggro=0
		end
		object = SelectEnemy(GetEnemyList(MyID,aggro))
		if object~=0 then
			MyState = CHASE_ST
			MyEnemy = object
			if TraceAIEnabled ~= 0 then TraceAI ("IDLEWALK_ST -> CHASE_ST : ATTACKED_IN") end
			if (FastChangeCount < FastChangeLimit and FastChange_I2C ==1) then
				return OnCHASE_ST()
			end
			return	
		end
		if (aggro==1 and HasTankTargets and TankMonsterCount < TankMonsterLimit) then
			object = SelectEnemy(GetEnemyList(MyID,-1))
			if (object ~= 0) then
				MyState = TANKCHASE_ST
				MyEnemy = object
				if TraceAIEnabled ~= 0 then TraceAI ("IDLEWALK_ST -> TANKCHASE_ST") end
				return
			end
		end
	end
	--Following
	local distance = GetDistanceAR(MyID,OwnerID)
	if ( distance > GetMoveBounds()) then		-- MYOWNER_OUTSIGNT_IN
		MyState = FOLLOW_ST
		if TraceAIEnabled ~= 0 then TraceAI ("IDLEWALK_ST -> FOLLOW_ST: Way too far away from owner "..distance) end
		return
	end
	if UseAutoHeal==3 then
		if DoHealingTasks(MyID) == 1 then 
			return
		end
	end
	DoAutoBuffs(-2)
	-- end of the usual idle tasks - now we have to do the idle walk part of it, which sucks. 
	local x,y=GetV(V_POSITION,MyID)
	local ox,oy=GetV(V_POSITION,OwnerID)
	local motion=GetV(V_MOTION,MyID)
	if (GetDistanceAPR(MyID,MyDestX,MyDestY)<=1) then --we're there.
		local isAmistr = GetHomunBaseType(MyID)==AMISTR
		if isAmistr and UseCastleRoute==1 and (UseIdleWalk==5 or UseIdleWalk==6) and RelativeRoute==0 and GetDistanceP(x,y,ox,oy) > 2 and CanCastle() then
			DoSkill(HAMI_CASTLE,5,MyID)
			if TraceAIEnabled ~= 0 then TraceAI("Castle Route: Casting castling on self") end
			-- we land on the owner's cell: continue the route from here instead of walking back
			-- to the point we just left and castling there again
			MyDestX,MyDestY=GetIdleWalkDest(MyID)
			return
		elseif UseCastleRoute==1 and isAmistr and RelativeRoute==0 then
			if TraceAIEnabled ~= 0 then TraceAI("We're set to use castling route, but can't, UseIdleWalk="..UseIdleWalk.." distance: "..GetDistanceP(x,y,ox,oy)) end
		end
		MyDestX,MyDestY=GetIdleWalkDest(MyID)
	elseif (GetDistanceAPR(MyID,MyDestX,MyDestY)>=1) and (IdleWalkTries > 6 or GetDistanceAPR(OwnerID,MyDestX,MyDestY) > GetMoveBounds()) then 
		MyDestX,MyDestY=GetIdleWalkDest(MyID)
		if MyDestX==ox and MyDestY==oy then
			MyDestX,MyDestY=Closest(MyID,MyDestX,MyDestY,1,1)
		end
		IdleWalkTries=0 
		if TraceAIEnabled ~= 0 then TraceAI("IDLEWALK_ST: New destination: "..MyDestX..","..MyDestY) end
		return Move(MyID,MyDestX,MyDestY)
	elseif motion == MOTION_STAND then
		if IdleWalkTries == 4 then
			MyDestX,MyDestY=Closest(MyID,MyDestX,MyDestY,1,1)
			if TraceAIEnabled ~= 0 then TraceAI("IDLEWALK_ST: Having a bit of trouble - adjust dest to: "..MyDestX..","..MyDestY) end
		end
		if TraceAIEnabled ~= 0 then TraceAI("IDLEWALK_ST: No move after "..IdleWalkTries.." trying again:"..MyDestX..","..MyDestY) end
		IdleWalkTries=IdleWalkTries+1
		return Move(MyID,MyDestX,MyDestY)
	else
		--we're en route
		return
	end
end

function GetIdleWalkDest(MyID)
	local mx,my=GetV(V_POSITION,MyID)
	local ox,oy=GetV(V_POSITION,OwnerID)
	local xoff,yoff=mx-ox,my-oy
	if TraceAIEnabled ~= 0 then TraceAI("Idlewalk"..xoff..","..yoff) end
	if UseIdleWalk==1 then --orbit
		local stepsize = 30
		if IdleWalkDistance > 4 then
			stepsize=30
		else
			stepsize=45
		end
		local temp=math.deg(math.atan2(xoff,yoff))+stepsize/2
		if temp < 0 then
			temp=temp+360
		end
		local step = math.floor(temp/stepsize) + 1
		local angle=math.rad(step*stepsize)
		local destx=math.ceil(math.sin(angle)*IdleWalkDistance)+ox
		local desty=math.ceil(math.cos(angle)*IdleWalkDistance)+oy
		if TraceAIEnabled ~= 0 then TraceAI("Orbit Dest: "..destx..","..desty.." owner: "..ox..","..oy.." mypos: "..mx..","..my) end
		return destx,desty	
	elseif UseIdleWalk==2 then -- Cross
		local temp=math.deg(math.atan2(xoff,yoff))+45
		if temp < 0 then
			temp=temp+360
		end
		local step = math.floor(temp/90)
		if TraceAIEnabled ~= 0 then TraceAI("Cross step "..step) end
		if step == 0 then -- north goes to south
			return ox,oy-IdleWalkDistance
		elseif step == 1 then -- east goes to north
			return ox,oy+IdleWalkDistance
		elseif step == 2 then -- south goes to west
			return ox-IdleWalkDistance,oy
		else  -- must be west!
			return ox+IdleWalkDistance,oy
		end
	elseif UseIdleWalk==3 then -- Rectangle
		local temp=math.deg(math.atan2(xoff,yoff))+22.5
		local tempt=temp
		if temp < 0 then
			temp=temp+360
		end
		local step = math.floor(temp/45) + 1
		local destx,desty = ox,oy
		if step > 0 and step < 4 then
			destx = ox + IdleWalkDistance
		elseif step >4 and step < 8 then
			destx = ox - IdleWalkDistance
		end
		if step ==8 or step == 1 or step == 7 then
			desty= oy + IdleWalkDistance 
		elseif step > 2 and step < 6 then
			desty=oy-IdleWalkDistance
		end
		if TraceAIEnabled ~= 0 then TraceAI("Rectangle Dest: "..destx..","..desty.." owner: "..ox..","..oy.." mypos: "..mx..","..my.." temp: "..temp.." "..tempt.." step: "..step) end
		return destx,desty
	elseif UseIdleWalk==4 then -- Random
		local step = math.random(0,359)
		local angle=math.rad(step)
		local destx=absceil(math.sin(angle)*IdleWalkDistance)+ox
		local desty=absceil(math.cos(angle)*IdleWalkDistance)+oy
		if TraceAIEnabled ~= 0 then TraceAI("Random Dest: "..destx..","..desty.." owner: "..ox..","..oy.." mypos: "..mx..","..my) end 
		return destx,desty	
	elseif UseIdleWalk==5 or UseIdleWalk==6 then -- Route walk
		local routelen=1
		local step = nil
		local dist = 999
		local posx,posy
		if RelativeRoute==1 then
			posx,posy=xoff,yoff
			if TraceAIEnabled ~= 0 then TraceAI("Relative route "..xoff..","..yoff) end	
		else
			if TraceAIEnabled ~= 0 then TraceAI("Absolute route "..mx..","..my) end	
			posx,posy=mx,my
		end
		
		for k,v in pairs(MyRoute) do
			routelen=k
			if v[1]==posx and v[2]==posy then 
				step=k
				dist=0
				if TraceAIEnabled ~= 0 then TraceAI("Route Analysis: on route cell "..posx..","..posy.." route step: "..k.." "..v[1]..","..v[2].." current step "..step.."/"..dist) end
			else 
				local distance=math.sqrt((v[1]-posx)^2+(v[2]-posy)^2)
				if distance < dist then
					dist=distance
					step=k
					if TraceAIEnabled ~= 0 then TraceAI("Route Analysis: "..posx..","..posy.." route step: "..k.." "..v[1]..","..v[2].." distance "..distance.." current step "..step.."/"..dist) end
				end
			end
		end
		-- now we're at position 'step'	
		local nextstep
		if RouteWalkDirection==1 and step==routelen then
			if UseIdleWalk==5 then
				RouteWalkDirection=-1
				nextstep=step-1
			else 
				nextstep=1
			end
		elseif RouteWalkDirection==-1 and step==1 then
			if UseIdleWalk==5 then
				RouteWalkDirection=1
				nextstep=2
			else 
				nextstep=routelen
			end
		else
			nextstep=step+1*RouteWalkDirection
		end
		if TraceAIEnabled ~= 0 then TraceAI("Route Walk - nextstep "..nextstep.." from "..step) end
		local destx,desty
		if RelativeRoute==1 then
			destx,desty = ox+MyRoute[nextstep][1],oy+MyRoute[nextstep][2]
		else
			destx,desty = MyRoute[nextstep][1],MyRoute[nextstep][2]
		end
		
		if TraceAIEnabled ~= 0 then TraceAI("Route Dest: "..destx..","..desty.." owner: "..ox..","..oy.." mypos: "..mx..","..my.." pos: "..posx..","..posy.." routelen: "..routelen.." "..dist.." step: "..step.." nextstep= "..nextstep) end
		return destx,desty
	else
		logappend("AAI_ERROR","Invalid UseIdleWalk made it all the way to GetIdleWalkDest()")
		UseIdleWalk=0
		return GetV(V_POSITION,MyID)
	end
end
--######################
--### DoAutoPushback ###
--######################

function DoAutoPushback(myid)
	local actors = GetActors()
	local x,y=GetV(V_POSITION,myid)
	for i,v in ipairs(actors) do
		if (IsMonster(v)==1 and IsFriendOrSelf(v)==0) then
			local tact= GetTact(TACT_PUSHBACK,v)
			local target =GetV(V_TARGET,v)
			if (tact==2 or (tact==1 and IsFriendOrSelf(target)==1))then				
				if TraceAIEnabled ~= 0 then TraceAI("Pushback: "..GetDistanceA(target,v)) end
				if (GetDistanceA(target,v) <= AutoPushbackThreshold and GetDistanceA(target,v)~=-1) then
					if TraceAIEnabled ~= 0 then TraceAI("Enemies close to me, using pushback") end
					local skill,level=GetPushbackSkill(MyID)
					if (skill<=0) then
						UseAutoPushback=0
					elseif (GetV(V_SP,myid) >= GetSkillInfo(skill,3,level) and GetV(V_SKILLATTACKRANGE,MyID,skill) >= GetDistanceA(myid,v)) then
						DoSkill(skill,level,v)
						return
					end
					break
				end
			end
		elseif (IsFriendOrSelf(v)==0 and PVPmode ~=0) then
			local tact= GetPVPTact(TACT_PUSHBACK,v)
			local target =GetV(V_TARGET,v)
			if (tact==2 or (tact==1 and IsFriendOrSelf(target)==1))then
				if (GetDistanceA(target,v) <= AutoPushbackThreshold) then
					if TraceAIEnabled ~= 0 then TraceAI("Enemies close to me, using pushback") end
					local skill,level=GetPushbackSkill(MyID)
					if (skill<=0) then
						UseAutoPushback=0
					elseif (GetV(V_SP,myid) >= GetSkillInfo(skill,3,level)) then
						DoSkill(skill,level,v)
						return
					end
					break
				end
			end
		end
	end
	return 1
end


--####################
--### DoKiteAdjust ###
--####################

function DoKiteAdjust(myid,enemy,minstep)
	local step
	local target=GetV(V_TARGET,enemy)
	if (IsFriend(target)==1 or target==MyID) then
		step=KiteStep
	else
		step=KiteParanoidStep
	end
	-- a monster with a long attack range needs a longer step to get out of it
	if minstep ~= nil and minstep > step then
		step=math.min(minstep,KiteBounds)
	end
	local x,y=GetV(V_POSITION,myid)
	local ox,oy=GetV(V_POSITION,OwnerID)
	local ex,ey=GetV(V_POSITION,enemy)
	local xoptions ={[2]=1,[0]=1,[1]=1}
	local yoptions ={[2]=1,[0]=1,[1]=1}
	local xdirection,ydirection=0,0
	if (x > ex) then
		xoptions[2]=0
	elseif (x < ex) then
		xoptions[1]=0
	else
		yoptions[0]=0
	end
	if (y > ey) then
		yoptions[2]=0
	elseif (y < ey) then
		yoptions[1]=0
	else
		xoptions[0]=0
	end
	if (ox > x) then
		if (xoptions[1]==1) then
			xdirection=1
		elseif (xoptions[0]==1) then
			xdirection=0
		elseif (xoptions[2]==1 and (ox-x+step) <= KiteBounds) then
			xdirection=-1
		elseif	(ey < y) then
			xdirection=0
		else
			xdirection=1
		end
	else
		if (xoptions[2]==1) then
			xdirection=-1
		elseif (xoptions[0]==1) then
			xdirection=0
		elseif (xoptions[1]==1 and (x-ox+step) <= KiteBounds) then
			xdirection=1
		elseif	(ey > y) then
			xdirection=0
		else
			xdirection=-1
		end
	end
	if (oy > y) then
		if (yoptions[1]==1) then
			ydirection=1
		elseif (yoptions[0]==1 and xdirection~=0) then
			ydirection=0
		elseif (yoptions[2]==1 and oy-y+step <= step) then
			ydirection=-1
		elseif	(ex > x and xdirection~=0) then
			ydirection=0
		else
			ydirection=1
		end
	else 
		if (yoptions[2]==1) then
			ydirection=-1
		elseif (yoptions[0]==1 and xdirection~=0) then
			ydirection=0
		elseif (yoptions[1]==1 and y-oy+step <= KiteBounds) then
			ydirection=1
		elseif	(ex < x and xdirection~=0) then
			ydirection=0
		else
			ydirection=-1
		end
	end
	if TraceAIEnabled ~= 0 then TraceAI("Kiteing in "..xdirection..","..ydirection.." direction") end
	MyDestX=x+step*xdirection
	MyDestY=y+step*ydirection
	Move(myid,MyDestX,MyDestY)
end

function FailSkillUse(mode) 
	local modex=mode
	if IsPlayer(mode)==1 then
		mode=13
	end
	if SkillFailCount[mode]==nil then 
		SkillFailCount[mode]=0
	end
	if SkillFailCount[mode] < SkillRetryLimit[mode] then
		if mode == -1 then -- attack state
			MySkillUsedCount=math.max(0,MySkillUsedCount-1)
		elseif mode==1 then
			GuardTimeout=1
		elseif mode==2 then
			QuickenTimeout=1
		elseif mode==3 then
			MagTimeout=1
		elseif mode==4 then
			SOffensiveTimeout=1
		elseif mode==5 then
			SDefensiveTimeout=1
		elseif mode==6 then
			-- These buffs share a watcher mode, but a refusal must only retry its own slot.
			if CastSkill == MH_TEMPERING or CastSkill == MH_LIGHT_OF_REGENE then
				SOwner2ndBuffTimeout=1
			else
				SOwnerBuffTimeout=1
			end
		elseif mode==7 then
			SightTimeout=1
		elseif mode==9 then
			ProvokeOwnerTimeout=1
		elseif mode==10 then
			SteinWandTimeout = 1
		elseif mode==11 then
			OffensiveOwnerTimeout = 1
		elseif mode==12 then
			DefensiveOwnerTimeout = 1
		elseif mode==13 then
			OtherOwnerTimeout = 1
		elseif IsPlayer(modex)==1 then
			--logappend("AAI_PKF","skill failed on"..mode)
			PKFriendsTimeout[modex]=1
		else
			OnFailUnknownMode(mode)
		end
		if TraceAIEnabled ~= 0 then TraceAI("Skill cast appears to have failed: Mode "..mode.." fail count "..SkillFailCount[mode].." will try again") end
		logappend("AAI_SKILLFAIL","Skill cast appears to have failed: Mode "..mode.." fail count "..SkillFailCount[mode].." will try again")
		SkillFailCount[mode]=SkillFailCount[mode]+1
	else
		if (mode~=nil and mode ~=0) then
		if TraceAIEnabled ~= 0 then TraceAI("Skill cast appears to have failed, but we're past the retry limit, so screw it: Mode "..mode.." fail count "..SkillFailCount[mode]) end
		logappend("AAI_SKILLFAIL","Skill cast appears to have failed, but we're past the retry limit, so screw it: Mode "..mode.." fail count "..SkillFailCount[mode])
		SkillFailCount[mode]=0
	end
	end
	AutoSkillTimeout = 1
	AutoSkillCastTimeout = 1
	if AutoSkillCooldown[CastSkill]~=nil then
		AutoSkillCooldown[CastSkill]=1
	end
	CastSkill=0
	CastSkillLevel=0
	CastSkillMode=0
	CastSkillTime=0
	CastSkillState=0	
end	

--########################
--### Main AI Function ###
--########################

function AI(myid)
	MyID = myid
	if LastAITime==GetTick() then --prevent AI from running twice in the same tick. 
		if TraceAIEnabled ~= 0 then TraceAI("double-AI() call detected, blocked") end
		return
	else
		if LastAITime + 400 < GetTick() and LastAITime > 10 then
			if TraceAIEnabled ~= 0 then TraceAI("Missed AI calls. Previous AI call was "..GetTick()-LastAITime.." ms ago") end
			logappend("AAI_SKILLFAIL", "Missed AI calls. Previous AI call was "..GetTick()-LastAITime.." ms ago")
			EnemyPosX = {0,0,0,0,0,0,0,0,0,0} --When we miss AI calls, that means our predictive motion is probly screwed up
			EnemyPosY = {0,0,0,0,0,0,0,0,0,0} --so flush this to prevent homun from getting confused by it, 
		end
		LastAIDelay=GetTick()-LastAITime
		LastAITime=GetTick()
		-- The enemy position history is shifted once per tick in "Position sensing" below,
		-- so it stays aligned with MyEnemies[]/MyStates[].
	end
	-- Values that can't change during one AI() call; read once instead of hundreds of GetV() calls per tick
	OwnerID = GetV(V_OWNER,myid)
	MyHomunType = GetV(V_HOMUNTYPE,myid)
	TactRowCache={}
	MobInfoCache={}
	ActorClassCache={}
	TactValueCache={}
	TargetPriorityCtx = nil
	TargetClusterWeightsCache = nil
	ActorPosCache = {}
	ActorMotionCache={}
	ActorTargetCache={}
	ActorHPCache={}
	if DoneInit== 0 then
		doInit(myid)
	end
	if HandleEleanorLifeState() then return end
	if AggressiveRelogTracking==1 then
		local OutFile
		if IsHomun(MyID)==1 then
			OutFile=io.open(AggressiveRelogPath.."H_"..OwnerID.."Time.lua","w")
		else
			OutFile=io.open(AggressiveRelogPath.."M_"..OwnerID.."Time.lua","w")
		end
		if OutFile~=nil then
			OutFile:write("LastAITime_ART="..LastAITime)
			OutFile:close()
		else
			if TraceAIEnabled ~= 0 then TraceAI("Failed to update time file for Aggressive Relog Tracking") end
			logappend("AAI_ERROR","Failed to update aggressive relog time tracking file for owner "..OwnerID)
		end
	end
	OnAIstart()
	-- ###AUTOFRIEND###
	-- Save the ID to a file so counterpart can friend it
	-- Why is it here instead of at the start?
	-- Because the client wont tell us our ID until AI() is called :-(
	if (NeedToDoAutoFriend==1 and NewAutoFriend==1) then
		if TraceAIEnabled ~= 0 then TraceAI("Now it's time to do the autofriend") end
		local owner=OwnerID
		local OutFile
		if (IsHomun(myid)==1) then
			OutFile=io.open(ConfigPath.."data/H_"..owner..".txt","w")
		else
			OutFile=io.open(ConfigPath.."data/M_"..owner..".txt","w")
		end
		if OutFile~=nil then
			OutFile:write (myid)
			OutFile:close()
		else
			if TraceAIEnabled ~= 0 then TraceAI("Failed to create autofriending file.") end
			logappend("AAI_ERROR","Failed to create autofriending file for owner "..OwnerID)
		end
		NeedToDoAutoFriend=0
	end
	
	--###BOOKKEEPING###
	
	
	-- Hackjob to fix strange behavior, with the timeouts being set to hours, days, or weeks in the future (suspect due to GetTick() returning bad numbers). 

	if GuardTimeout-GetTick() > 350000 then
		logappend("AAI_ERROR","Guard timeout was "..GuardTimeout.." time is "..GetTick())
		GuardTimeout=1
	end
	if MagTimeout-GetTick() > 350000 then
		logappend("AAI_ERROR","Mag timeout was "..MagTimeout.." time is "..GetTick())
		MagTimeout=1
	end
	if QuickenTimeout-GetTick() > 1205000 then
		logappend("AAI_ERROR","Quicken timeout was "..QuickenTimeout.." time is "..GetTick())
		QuickenTimeout=1
	end
	if SOffensiveTimeout-GetTick() > 350000 then
		logappend("AAI_ERROR","Homun S offensive timeout was "..SOffensiveTimeout.." time is "..GetTick())
		SOffensiveTimeout=1
	end
	if SDefensiveTimeout-GetTick() > 350000 then
		logappend("AAI_ERROR","Homun S defensive timeout was "..SDefensiveTimeout.." time is "..GetTick())
		SDefensiveTimeout=1
	end
	if SOwnerBuffTimeout-GetTick() > 6000000 then
		logappend("AAI_ERROR","Homun S owner buff timeout was "..SOwnerBuffTimeout.." time is "..GetTick())
		SOwnerBuffTimeout=1
	end
	if SOwner2ndBuffTimeout-GetTick() > 6000000 then
		logappend("AAI_ERROR","Homun S owner buff timeout was "..SOwner2ndBuffTimeout.." time is "..GetTick())
		SOwner2ndBuffTimeout=1
	end
	if OffensiveOwnerTimeout-GetTick() > 6000000 then
		logappend("AAI_ERROR","Offensive owner buff timeout was "..OffensiveOwnerTimeout.." time is "..GetTick())
		OffensiveOwnerTimeout=1
	end
	if DefensiveOwnerTimeout-GetTick() > 6000000 then
		logappend("AAI_ERROR","Defensive owner buff timeout was "..DefensiveOwnerTimeout.." time is "..GetTick())
		DefensiveOwnerTimeout=1
	end
	if OtherOwnerTimeout-GetTick() > 6000000 then
		logappend("AAI_ERROR","Other owner buff timeout was "..OtherOwnerTimeout.." time is "..GetTick())
		OtherOwnerTimeout=1
	end
	if MyMaxSP~=GetV(V_MAXSP,MyID) then
		AdjustCapriceLevel()
		MyMaxSP=GetV(V_MAXSP,MyID)
	end
	if AIInitTick==0 or AIInitTick==1 or AIInitTick==nil then
		AIInitTick=GetTick()
	end
	FastChangeCount = 0
	--###For UseSmartBulwark:
	if UseSmartBulwark==1 then
		MyBuffSPCost=0
		for k,v in pairs(MyBuffSPCosts) do
			MyBuffSPCost=MyBuffSPCost+v
		end
	end

	--###DATA GATHERING###
	for k,v in pairs(Unreachable) do
		if (IsOutOfSight(myid,k)==true or GetActorMotion(k)==MOTION_DEAD or (IsFriendOrSelf(GetActorTarget(k))==1) and GetActorMotion(k)~=MOTION_STAND) then
			Unreachable[k]=nil
			if TraceAIEnabled ~= 0 then TraceAI("Marking as reachable"..k) end
		end
	end
	
	-- Position sensing
	local x,y=GetV(V_POSITION,MyID)
	local ox,oy=GetV(V_POSITION,OwnerID)
	local ex,ey=0,0
	if MyEnemy ~= 0 then
		ex,ey=GetV(V_POSITION,MyEnemy)
	end
	--myposlog=""
	for v=10,2,-1 do
		MyASAPBuffs[v],MyPosX[v],MyPosY[v],OwnerPosX[v],OwnerPosY[v],EnemyPosX[v],EnemyPosY[v],MyMotions[v],MyStates[v],MyEnemies[v]=MyASAPBuffs[v-1],MyPosX[v-1],MyPosY[v-1],OwnerPosX[v-1],OwnerPosY[v-1],EnemyPosX[v-1],EnemyPosY[v-1],MyMotions[v-1],MyStates[v-1],MyEnemies[v-1]
	end	
	MyPosX[1],MyPosY[1],OwnerPosX[1],OwnerPosY[1],EnemyPosX[1],EnemyPosY[1],MyMotions[1],MyStates[1],MyEnemies[1]=x,y,ox,oy,ex,ey,GetV(V_MOTION,MyID),MyState,MyEnemy
	-- Grappling style gains spheres from damage taken. Fighting style uses throttled
	-- attack attempts in OnATTACK_ST because some clients hide our attack animation.
	if MyHomunType == ELEANOR then
		if MyMotions[1] == MOTION_DAMAGE or (MyEnemy ~= 0 and GetV(V_TARGET, MyEnemy) == MyID) then
			EleanorLastHitTick = GetTick()
		end
		local gain = false
		if EleanorMode == GRAPPLING_MODE then
			gain = MyMotions[1] == MOTION_DAMAGE and MyMotions[2] ~= MOTION_DAMAGE
		end
		if gain then
			local before = math.floor(MySpheres)
			MySpheres = math.min(10, MySpheres + 1 / SphereTrackFactor)
			if math.floor(MySpheres) ~= before then
				UpdateTimeoutFile()
			end
		end
	end
	if MyState==PROVOKE_ST then
		MyASAPBuffs[1]=MyASAPBuffs[2]
	else
		MyASAPBuffs[1]=0
	end
	--for v=1,10 do
	--	myposlog=myposlog.." "..MyPosX[v]..","..MyPosY[v]
	--end
	--TraceAI("MyPosLog "..myposlog.." x="..x.."y="..y)
	if x~=MyPosX[2] or y~=MyPosY[2] then
		--TraceAI("we moved")
		LastMovedTime=GetTick()
	end
	-- Actor list preprocessing
	local actors=GetActors()
	UpdateSafeMapDetection(actors)
	local friendIds = {}
	HasTankTargets = false
	Actors={}
	OldPlayers=Players
	Players={}
	Monsters={}
	Summons={}
	Retainers={}
	Targets={}
	TakenCells={} --OccupiedCellDetection 
	local tMobID=""
	TankMonsterCount=0
	local seralegionCount=0
	local seralegionActive=0
	local seralegionBugged=0

	local logActors = LogEnable["AAI_ACTORS"]==1
	local myx, myy = x, y
	-- hoisted out of the actor loop: the answer cannot change during one AI() call
	local selfIsHomun = MyHomunType ~= nil
	local myxmin, myxmax = myx - 20, myx + 20
	local myymin, myymax = myy - 20, myy + 20
	for i, v in ipairs(actors) do
		local x, y = GetPos(v)
		TakenCells[(x + 2048) * 4096 + (y + 2048)] = 1
		-- AAIActors only remembers which actors were already logged, so skip it when logging is off
		if logActors and AAIActors[v] ~= 1 then
			if selfIsHomun then
				logappend("AAI_ACTORS", "Actor " .. v .. " type " .. GetV(V_HOMUNTYPE, v) .. " at " .. x .. "," .. y .. " Is M=" .. IsMonster(v))
			else
				logappend("AAI_ACTORS", "Actor " .. v .. " mertype " .. GetV(V_MERTYPE, v) .. " at " .. x .. "," .. y .. " Is M=" .. IsMonster(v))
			end
			AAIActors[v] = 1
		end
		if x == 174 and 33 == y and GetActorClass(v) == 1102 and GetActorMotion(v) == MOTION_STAND then
			-- This is the eden group bathory, ignore it.
		else
			-- same test as IsOutOfSight(myid,v), without fetching both positions again
			if x ~= -1 and myx ~= -1 and x >= myxmin and x <= myxmax and y >= myymin and y <= myymax then
				Actors[v] = 1
				-- remembered for the FriendTargets build after this loop; every actor counts here,
				-- not only players, so a retainer homunculus/mercenary is included too
				if v ~= MyID and (v == OwnerID or MyFriends[v] == FRIEND or MyFriends[v] == RETAINER) then
					friendIds[#friendIds + 1] = v
				end
				--TraceAI(v.." of type "..GetV(V_HOMUNTYPE,v).." in sight")
				if MyHomunType == SERA then
					local actortype = GetActorClass(v)
					if (actortype > 2157 and actortype < 2161) then
						seralegionCount = seralegionCount + 1
						if GetActorMotion(v) == MOTION_STAND and GetDistanceAR(MyID, v) > 3 then
							seralegionBugged = seralegionBugged + 1
						else
							seralegionActive = seralegionActive + 1
						end
					end
				end
				-- DetectPrivateServer only acts on rAthena/Hercules ids (>= 110000000); checking the id
				-- here avoids a call per actor per tick on official servers
				if ServerType ~= SERVER_PRIVATE and v >= 110000000 then
					DetectPrivateServer(v)
				end
				if (IsPlayer(v)==1) then
					Players[v]=1
					if MyFriends[v]==FRIEND and OwnerID~=v then --Newly appeared on screen
						if OldPlayers[v]~=1 or AggressiveAutofriend then
							local newfriendhidfile=io.open(ConfigPath.."data/H_"..v..".txt","r")
							local newfriendmidfile=io.open(ConfigPath.."data/M_"..v..".txt","r")
							if TraceAIEnabled ~= 0 then TraceAI("new friend on screen, checking H_ID"..v) end
							if newfriendhidfile~=nil then
								if TraceAIEnabled ~= 0 then TraceAI("h_id found"..v) end
								local newfriendhid=newfriendhidfile:read("*line")
								if newfriendhid~=nil then
									if TraceAIEnabled ~= 0 then TraceAI("h_id: "..newfriendhid) end
									MyFriends[newfriendhid+1-1]=RETAINER --crude type conversion
								end
								newfriendhidfile:close()
							end
							if newfriendmidfile ~= nil then
								if TraceAIEnabled ~= 0 then TraceAI("new friend on screen, checking M_ID" .. v) end
								local newfriendmid = newfriendmidfile:read("*line")
								if TraceAIEnabled ~= 0 then TraceAI("m_id found" .. v) end
								if newfriendmid ~= nil then
									if TraceAIEnabled ~= 0 then TraceAI("m_id: " .. newfriendmid) end
									MyFriends[newfriendmid + 1 - 1] = RETAINER
								end
								newfriendmidfile:close()
							end
						end	
					end
				-- some clients report our own homunculus/mercenary as a monster; without the
				-- friend check it targets itself (always the closest) and never attacks anything
				elseif IsMonster(v)==1 and IsFriendOrSelf(v)==0 then
					--TraceAI(v.." of type "..GetV(V_HOMUNTYPE,v).." is a monster")
					if LiveMobID == 1 and selfIsHomun then
						tMobID=tMobID.."MobID["..v.."]="..GetV(V_HOMUNTYPE,v).."\n"
					end
					Monsters[v]=1
					if (IsSummonID(v)==1) then
						Summons[v]=1
					end
					if (AutoDetectPlant==1 and IsActive[v]~=1 and not selfIsHomun) then
						if (GetV(V_MOTION,v)==MOTION_STAND or GetV(V_MOTION,v)==MOTION_DAMAGE or GetV(V_MOTION,v)==MOTION_DEAD) then
							IsActive[v]=0
						else
							IsActive[v]=1
						end
					end
					local basicTact = GetTact(TACT_BASIC,v)
					if basicTact==TACT_TANK or basicTact==TACT_TANKMOB then
						HasTankTargets = true
						if basicTact==TACT_TANK and GetActorTarget(v)==MyID then
							TankMonsterCount=TankMonsterCount+1
						end
					end
					local motionclass=MotionClassLU[GetActorMotion(v)]
					if motionclass==nil then 
						motionclass=3 
					end --CHANGE
					--TraceAI(v.." of type "..GetV(V_HOMUNTYPE,v).." "..motionclass)
					if (motionclass~=-1 and (IsActive[v]==1 or AutoDetectPlant~=1 or selfIsHomun)) then 
						--TraceAI(v.." of type "..GetV(V_HOMUNTYPE,v).." target added")
						Targets[v]={motionclass,GetTargetClass(GetActorTarget(v))}
					end
				elseif IsSummonID(v)==1 or (ServerType==SERVER_PRIVATE and v~=MyID and v~=OwnerID) then
					Retainers[v]=1
				end
				
			end
		end
	end

	LogTargetingSnapshot(actors)

	if LiveMobID == 1 and IsHomun(MyID)==1 and tMobID ~="" then
		local midoutfile=io.open(AggressiveRelogPath.."MobID.lua","w")
		if midoutfile~=nil then
			midoutfile:write(tMobID)
			midoutfile:close()
		else
			if TraceAIEnabled ~= 0 then TraceAI("Failed to update MobID - check permissions and/or AggressiveRelogPath.") end
			logappend("AAI_ERROR","Failed to update aggressive relog time tracking file for owner "..OwnerID)
		end
	end
	if LiveMobID == 1 and IsHomun(MyID)==0 then
		MobID={}
		if pcall(function () dofile(AggressiveRelogPath.."MobID.lua") end) then
			-- do nothing
		else
			logappend("AAI_ERROR", "Failed to load MobID from "..AggressiveRelogPath.."MobID.lua")
		end
	end
	if MyHomunType==SERA then
		for t=1,4 do
			SeraLegionTotalHist[t+1]=SeraLegionTotalHist[t]
			SeraLegionBugHist[t+1]=SeraLegionBugHist[t]
		end
		SeraLegionTotalHist[1]=seralegionCount
		SeraLegionBugHist[1]=seralegionBugged
		SeraLegionCount=math.max(SeraLegionTotalHist[1],SeraLegionTotalHist[2],SeraLegionTotalHist[3],SeraLegionTotalHist[4],SeraLegionTotalHist[5])
		SeraLegionBugged=math.min(SeraLegionBugHist[1],SeraLegionBugHist[2],SeraLegionBugHist[3],SeraLegionBugHist[4],SeraLegionBugHist[5])
		SeraLegionActive=SeraLegionCount-SeraLegionBugged
		if SeraLegionCount==0 and GetTick() > AutoSkillTimeout and GetTick() < AutoSkillCooldown[MH_SUMMON_LEGION] then
			--Why are we in cooldown when there are no bugs out? Cast must have failed, or something killed them. 
			AutoSkillCooldown[MH_SUMMON_LEGION]=1
			if TraceAIEnabled ~= 0 then TraceAI("Sera Legion: Legion cooldown canceled, bugs not present") end
		elseif SeraLegionBugged > 2 and ServerType ~= SERVER_PRIVATE then
			-- on rAthena a recast with the bugs alive spawns nothing, so it is never worth it
			AutoSkillCooldown[MH_SUMMON_LEGION]=1
			if TraceAIEnabled ~= 0 then TraceAI("Sera Legion: Legion cooldown canceled, bugs bugged") end
		end
	end
	if PVPmode==1 then
		for k,v in pairs(Players) do
			--logappend("AAI_PVP",k.." ("..GetV(V_HOMUNTYPE,k)..") Motion: "..FormatMotion(GetV(V_MOTION,k)).."Is monster? "..IsMonster(k))
			if IsHomun(MyID)==1 then
				if TraceAIEnabled ~= 0 then TraceAI("PVP: Player "..k.." ("..GetV(V_HOMUNTYPE,k)..") Motion: "..FormatMotion(GetV(V_MOTION,k)).."Is monster? "..IsMonster(k)) end
			else
				if TraceAIEnabled ~= 0 then TraceAI("PVP: Player "..k.."  Motion: "..FormatMotion(GetV(V_MOTION,k)).."Is monster? "..IsMonster(k)) end
			end
			if IsMonster(k)==1 then
				Targets[k] = {MotionClassLU[GetActorMotion(k)],GetTargetClass(GetActorTarget(k))}
			end
		end
	end
	
	--New autofriend routine
	-- MobID/IsActive were just refreshed, so drop tactics resolved earlier in this tick. Only
	-- mercenaries use them to find a monster's class; a homunculus reads it from the client.
	if IsHomun(myid)==0 then
		TactRowCache={}
		MobInfoCache={}
		TactValueCache={}
		TargetPriorityCtx = nil
		TargetClusterWeightsCache = nil
	end
	-- Friend targets for this tick: built from the friends found in the actor loop above, after
	-- the MobID refresh so mercenaries use the current class data. GetFriendTargets() just
	-- returns this table, so the AI does not walk every actor a second time when idle/chasing.
	ClearTable(FriendTargets)
	for i = 1, #friendIds do
		local fid = friendIds[i]
		local fmotion = GetActorMotion(fid)
		local ftarget = GetActorTarget(fid)
		if ftarget ~= nil and IsMonster(ftarget) == 1 and IsFriendOrSelf(ftarget) == 0
			and FriendAttack[fmotion] == 1 then
			local tact = GetTact(TACT_BASIC, ftarget)
			if tact > 0 and tact ~= 9 then
				FriendTargets[ftarget] = {MotionClassLU[GetActorMotion(ftarget)], GetTargetClass(ftarget),
					tact, GetTact(TACT_CAST, ftarget)}
			end
		end
	end

	if (NewAutoFriend==1 and AssumeHomun==1) then
		local friendedOK=0
		local retainercount=0
		for k,v in pairs(Retainers) do
			if (k~=MyID) then
				retainercount=retainercount+1
				if (MyFriends[k]==2) then
					friendedOK=1
				end
			end
		end	
		-- the counterpart's ID file is read at most every 2 s instead of on every tick
		if (friendedOK==0 and GetTick() >= (NextAutoFriendRead or 0)) then
			NextAutoFriendRead = GetTick() + 2000
			local owner=OwnerID
			local InFile
			if (IsHomun(myid)==1) then
				InFile=io.open(ConfigPath.."data/M_"..owner..".txt","r")
			else
				InFile=io.open(ConfigPath.."data/H_"..owner..".txt","r")
			end
			if InFile~=nil then
				local retainerid=InFile:read("*a")
				InFile:close()
				retainerid=tonumber(retainerid)
				if (retainerid ~=nil) then
					MyFriends[retainerid]=2
				end
			end
		end
	end
	--SP+Skillfail Watcher
	local clearcastskill=0  --There are a buncha globals that need to be zeroed when we're done watching for skill cast success or failure. However, after the initial round of skill failure checking, we still need to know what this skill was in order to check what the skill was. Also, we need to make sure we don't call FailSkillUse() if it looks like it failed, but the SP for it was used. So we set this to 1 if we see it successfully cast, 2 if failed, and then act appropriately afterwards.
	local sp = GetV(V_SP,MyID)
	local interruptedOffensiveCast = false
	if CastSkill~=0 then
		local castskillold = CastSkill
		local castskilloldlvl = CastSkillLevel -- remember these for the SP watcher down below. 
		local needsExplicitConfirmation = MyHomunType == ELEANOR
			and (CastSkill == MH_SONIC_CRAW or CastSkill == MH_TINDER_BREAKER or CastSkill == MH_STYLE_CHANGE)
		local skillcastingtime = GetSkillInfo(CastSkill,4,CastSkillLevel)+GetSkillInfo(CastSkill,5,CastSkillLevel)*CastTimeRatio
		logappend("AAI_SKILLFAIL", "Skillfail Watcher active: "..FormatSkill(CastSkill,CastSkillLevel).."mode"..CastSkillMode.."delay "..LastAIDelay.." motion "..GetV(V_MOTION,MyID))
		-- the client doesn't call AI() while casting, so the first call after a pause is when the cast
		-- (and its after-cast delay) ended; the server's cooldown starts there, which can be later
		-- than DoSkill's CastTimeRatio estimate
		if LastAIDelay > 220 and AutoSkillCooldown[CastSkill] ~= nil and AutoSkillCooldown[CastSkill] > 1 then
			local reuse = GetSkillInfo(CastSkill,9,CastSkillLevel)
			if reuse > 0 then
				AutoSkillCooldown[CastSkill] = math.max(AutoSkillCooldown[CastSkill],
					GetTick() + reuse - GetSkillInfo(CastSkill,6,CastSkillLevel))
			end
		end
		if GetSkillInfo(CastSkill,4,CastSkillLevel)+GetSkillInfo(CastSkill,5,CastSkillLevel) == 0 then 
			if LastAIDelay > 500 and not needsExplicitConfirmation then
				--Skill cast successfully
				if TraceAIEnabled ~= 0 then TraceAI("Delay watcher: Skill use successful - mode "..CastSkillMode.." skill "..FormatSkill(CastSkill,CastSkillLevel).." LastAIDelay "..LastAIDelay) end
				logappend("AAI_SKILLFAIL","successful skill use detected - mode "..CastSkillMode.." skill "..FormatSkill(CastSkill,CastSkillLevel).." LastAIDelay "..LastAIDelay)
				clearcastskill=1
				LastASAPTargBuffTime	=0
				LastASAPTargBuffTarg	=0
				LastASAPTargBuffMode	=0
			elseif GetTick() - CastSkillTime > 1000 then
				--Musta failed, we tried to use an instant cast skill 1 second ago and still no sign of it and no sign of delay.
				if TraceAIEnabled ~= 0 then TraceAI("Delay watcher: no sign of instacast skill casting 1 second later - failed. mode: "..CastSkillMode.." skill "..FormatSkill(CastSkill,CastSkillLevel)) end
				logappend("AAI_SKILLFAIL", "no sign of instacast skill casting 1 second later - failed. mode: "..CastSkillMode.." skill "..FormatSkill(CastSkill,CastSkillLevel).." SP "..GetV(V_SP,MyID).."/"..GetV(V_MAXSP,MyID).." needs "..GetSkillInfo(CastSkill,3,CastSkillLevel).." spheres "..(MySpheres or 0))
				clearcastskill=2
			end
		else
			if GetV(V_MOTION,MyID)==MOTION_CASTING then
				CastSkillState=1
			elseif CastSkillState>0 then
				if LastAIDelay > 220 and GetTick() >= CastSkillTime + skillcastingtime then
					--Skill cast successfully
					if TraceAIEnabled ~= 0 then TraceAI("Delay watcher: Skill use successful detected by delay - mode "..CastSkillMode.." skill "..FormatSkill(CastSkill,CastSkillLevel).." LastAIDelay "..LastAIDelay) end
					logappend("AAI_SKILLFAIL","successful skill use detected by delay - mode "..CastSkillMode.." skill "..FormatSkill(CastSkill,CastSkillLevel).." LastAIDelay "..LastAIDelay)
					clearcastskill=1
				else
					CastSkillState=CastSkillState+1
					if CastSkillState > 2 then
						local flinch=0
						for v=1,10,1 do
							if MyMotions[v]==MOTION_DAMAGE then
								flinch=1
								break
							end
						end
						if flinch==1 or GetTick() < CastSkillTime + skillcastingtime then
							interruptedOffensiveCast = flinch == 1 and GetTick() < CastSkillTime + skillcastingtime
								and CastSkillMode == 0 and CastSkillEnemy ~= nil and CastSkillEnemy ~= 0
								and not IsOutOfSight(MyID, CastSkillEnemy)
								and GetV(V_MOTION, CastSkillEnemy) ~= MOTION_DEAD
								and IsInAttackSight(MyID, CastSkillEnemy, CastSkill, CastSkillLevel) == true
							if TraceAIEnabled ~= 0 then TraceAI("Delay watcher: Skill casting detected, but no delay - cast was broken: "..CastSkillMode.." skill "..FormatSkill(CastSkill,CastSkillLevel).." flinch: "..flinch.." expected cast completion: "..(skillcastingtime + CastSkillTime)) end
							logappend("AAI_SKILLFAIL", "Skill casting detected, but no delay - cast was broken: "..CastSkillMode.." skill "..FormatSkill(CastSkill,CastSkillLevel).." flinch: "..flinch.." expected cast completion: "..(skillcastingtime + CastSkillTime))
							clearcastskill=2
						else
							if TraceAIEnabled ~= 0 then TraceAI("Delay watcher: Skill use successful - was seen casting, and no sign of interruption, no delay. mode "..CastSkillMode.." skill "..FormatSkill(CastSkill,CastSkillLevel).." LastAIDelay "..LastAIDelay) end
							logappend("AAI_SKILLFAIL","Skill use successful - was seen casting, and no sign of interruption, no delay. mode"..CastSkillMode.." skill "..FormatSkill(CastSkill,CastSkillLevel).." LastAIDelay "..LastAIDelay)
							clearcastskill=1
						end
					end
				end
			else -- CastSkillState is 0, so the skill hasn't started casting, but just in case it slipped by:
				if not needsExplicitConfirmation and (CastInterruptUnconfirmed ~= 1 or not IsOffensiveCastSkill(CastSkill)) and LastAIDelay > 220
					and GetTick() >= CastSkillTime + skillcastingtime then
					clearcastskill = 1
				elseif GetTick() - CastSkillTime > math.max(1000, skillcastingtime) then
					if TraceAIEnabled ~= 0 then TraceAI("Delay watcher: no sign of skill casting 1 second later - failed. mode: "..CastSkillMode.." skill "..FormatSkill(CastSkill,CastSkillLevel)) end
					logappend("AAI_SKILLFAIL", "no sign of skill casting 1 second later - failed. mode: "..CastSkillMode.." skill "..FormatSkill(CastSkill,CastSkillLevel))
					clearcastskill=2
				end
			end
		end
		-- sp watcher: the exact cost between two ticks, or (if SP regen landed in between) a drop of
		-- about the cost since the request; nothing else lowers a homunculus/mercenary's SP
		local castcost = GetSkillInfo(castskillold,3,castskilloldlvl)
		local regentol = RegenTick[1] > 0 and RegenTick[1] or math.floor(GetV(V_MAXSP,MyID)/100)+3
		local spdrop = CastSkillSP ~= nil and CastSkillSP - sp or 0
		if sp-MyLastSP == RegenTick[1] - castcost or MyLastSP - sp == castcost or (castcost > 0 and spdrop > 0 and spdrop >= castcost - regentol) then
			--if IsHomun(myid)==0 then
				if TraceAIEnabled ~= 0 then TraceAI("SP watcher: Skill use successful - mode "..CastSkillMode.." skill "..FormatSkill(CastSkill,CastSkillLevel).." LastAIDelay "..LastAIDelay) end
				logappend("AAI_SKILLFAIL","successful skill use detected by SP use - mode "..CastSkillMode.." skill "..FormatSkill(CastSkill,CastSkillLevel).." LastAIDelay "..LastAIDelay)
				clearcastskill=1
			--end
			if sp-MyLastSP == RegenTick[1] - GetSkillInfo(castskillold,3,castskilloldlvl) then
				LastSPTime=GetTick()
			end
		elseif MyLastSP<= sp then
			if sp-MyLastSP==RegenTick[1] and RegenTick[1]~=0 then
				LastSPTime=GetTick()
			end
		end
	else
		if sp-MyLastSP == RegenTick[1] and RegenTick[1]~=0 then 
			LastSPTime=GetTick()
		elseif sp-MyLastSP > 100 then
			-- do nothing, owner aid-potted it, ignore this
		elseif sp-MyLastSP > RegenTick[1] or (sp-MyLastSP < RegenTick[1] and sp-MyLastSP > 0)  then
			LastSPTime=GetTick()
			if sp-MyLastSP > math.floor(GetV(V_MAXSP,MyID)/100)+3 then -- this could be the correct tick to use
				for v=3,2,-1 do
					RegenTick[2][v]=RegenTick[2][v-1]
				end
				RegenTick[2][1]=sp-MyLastSP
				local tickcount=0
				for k,v in pairs(RegenTick[2]) do
					if v~=sp-MyLastSP then
						break
					end
					tickcount=k
				end
				if tickcount==3 then
					RegenTick[1]=sp-MyLastSP
					if TraceAIEnabled ~= 0 then TraceAI("Watcher: New SP Regen tick set: "..RegenTick[1]) end
					logappend("AAI_SKILLFAIL","New SP Regen tick set: "..RegenTick[1])
					UpdateTimeoutFile()
				end
			end
		end
	end
	if clearcastskill==1 then
		if CastSkillMode == 0 then
			RecordOffensiveCastResult(CastSkill, CastSkillLevel, true, false)
		end
		-- Style Change went through (any watcher branch: it has no cast time, so the instant
		-- branch is the usual one): the server flipped Eleanor's style
		if CastSkill==MH_STYLE_CHANGE then
			if EleanorMode==GRAPPLING_MODE then
				EleanorMode=FIGHTING_MODE
			else
				EleanorMode=GRAPPLING_MODE
			end
			EleanorModeResyncPending=0
			EleanorModeChangedTick=GetTick()
			UpdateTimeoutFile()
		elseif MyHomunType == ELEANOR and (CastSkill == MH_SONIC_CRAW or CastSkill == MH_TINDER_BREAKER) then
			local confirmedMode = CastSkill == MH_SONIC_CRAW and FIGHTING_MODE or GRAPPLING_MODE
			if EleanorMode ~= confirmedMode then
				EleanorMode = confirmedMode
				EleanorModeChangedTick = GetTick()
				logappend("AAI_SKILLFAIL", "Eleanor style confirmed by "..FormatSkill(CastSkill, CastSkillLevel)..": "..confirmedMode)
				UpdateTimeoutFile()
			end
			EleanorModeResyncPending=0
		end
		SkillCastResult(CastSkill,CastSkillLevel,true)
		SkillFailCount[CastSkillMode]=0
		--LavaSlideMode=constant
		if (LavaSlideMode==4 and CastSkill==MH_LAVA_SLIDE) then
			SightTimeout=GetTick()+500
		end
		local confirmedBuff = CastSkillMode ~= 0
		CastSkill=0
		CastSkillLevel=0
		CastSkillMode=0
		CastSkillTime=0
		CastSkillState=0
		if confirmedBuff then
			UpdateTimeoutFile() -- the buff's timeout was saved as 0 while unconfirmed
		end
	elseif clearcastskill==2 then
		if CastInterruptUnconfirmed == 1 and CastSkillMode == 0 and CastSkillEnemy
			and CastSkillEnemy ~= 0 and not IsOutOfSight(MyID, CastSkillEnemy)
			and GetV(V_MOTION, CastSkillEnemy) ~= MOTION_DEAD
			and IsInAttackSight(MyID, CastSkillEnemy, CastSkill, CastSkillLevel) == true
			and sp >= GetSkillInfo(CastSkill, 3, CastSkillLevel) then
			interruptedOffensiveCast = true
		end
		local modeResynced = CastSkillMode == 0 and CastSkillState == 0 and TryEleanorModeResync(CastSkill)
		RecordOffensiveCastResult(CastSkill, CastSkillLevel, false, interruptedOffensiveCast)
		-- Only a cast that never started can be a refused level; a broken cast was accepted.
		SkillCastResult(CastSkill,CastSkillLevel,CastSkillState>0)
		-- A refused sphere skill means we had fewer spheres than we thought (DoSkill already took the
		-- cost off the estimate): fall to one short of the cost, so it takes a few more counted
		-- hits before the AI tries again.
		local refusedCost = SkillSphereCost and SkillSphereCost[CastSkill]
		if MyHomunType == ELEANOR and CastSkillState == 0 and refusedCost ~= nil and refusedCost > 0 then
			if CastSkill == MH_SONIC_CRAW or CastSkill == MH_TINDER_BREAKER then
				ComboSCTimeout = 0
				ComboSVTimeout = 0
			end
			if modeResynced then
				MySpheres = math.min(10, MySpheres + refusedCost)
			elseif CastSkill == MH_SILVERVEIN_RUSH or CastSkill == MH_MIDNIGHT_FRENZY or CastSkill == MH_CBC or CastSkill == MH_EQC then
				-- Follow-ups can fail because their combo or target disappeared, not only
				-- because of spheres. Do not erase the estimate for those failures.
				ComboSCTimeout = 0
				ComboSVTimeout = 0
			else
				MySpheres = refusedCost - 1
			end
			UpdateTimeoutFile()
		end
		if CastSkillMode==0 then
			CastSkill=0
			CastSkillLevel=0
			CastSkillTime=0
			CastSkillState=0
		else
			FailSkillUse(CastSkillMode)
		end
	end
	MyLastSP=sp
	--###COMMAND PROCESSING###
	local msg	= GetMsg (myid)			-- command
	local rmsg	= GetResMsg (myid)		-- reserved command
	
	if msg[1] == NONE_CMD then
		if rmsg[1] ~= NONE_CMD then
			if List.size(ResCmdList) < 10 then
				List.pushright (ResCmdList,rmsg)
			end
		end
	else
		List.clear (ResCmdList)	-- »õ·Î¿î ¸í·ÉÀÌ ÀÔ·ÂµÇ¸é ¿¹¾à ¸í·ÉµéÀº »èÁ¦ÇÑ´Ù.  
		ProcessCommand (msg)	-- ¸í·É¾î Ã³¸® 
	end
	
	
	-- Explicit player commands are still handled above; automatic actions must not
	-- cancel an in-progress cast by attacking, moving or requesting another skill.
	local pendingCastTime = CastSkill ~= 0 and
		(GetSkillInfo(CastSkill, 4, CastSkillLevel) + GetSkillInfo(CastSkill, 5, CastSkillLevel) * CastTimeRatio) or 0
	if msg[1] == NONE_CMD and (GetV(V_MOTION, MyID) == MOTION_CASTING
		or (CastSkill ~= 0 and GetTick() < CastSkillTime + pendingCastTime)) then
		return
	end

	OnAImiddle()
	if UseDamageDanger == 1 and IsHomun(MyID)==1 then
		DamageSample(MyID)
	end
	
	--###EMERGENCY HANDLING###
	
	-- Avoid Routine
	if (IsHomun(MyID)==1 and UseAvoid==1 and (GetTick()-AIInitTick) > 5000) then
		for i,v in ipairs(actors) do
			if MyAvoid[GetV(V_HOMUNTYPE,v)]==1 then
				os.exit()
			end
		end
	end
	if UseAutoHeal==1 then
		if DoHealingTasks(MyID) == 1 then
			return
		end
	end
	
	-- Prevent from being left behind
	-- Used only in critical (merc out of MoveBounds) situations
	-- Otherwise, IDLE_ST handles it
	
	local dist2owner=GetDistanceRect(MyID,OwnerID)
	local commandedFight = CommandedFightStay == 1 and MyEnemy ~= 0 and MyEnemy == CommandedEnemy
		and (MyState == CHASE_ST or MyState == ATTACK_ST)
	if (MyState ~=FOLLOW_ST and dist2owner > GetMoveBounds() and not commandedFight) then
		MyState=FOLLOW_ST
	end
	--Cancel all action during the spawn invulnerability
	if (GetTick() < (MyStart + SpawnDelay)) then
		return
	end
	if ApplyEleanorPreferredStyle() then return end
	if GetHomunBaseType(MyID)==AMISTR and UseCastleDefend ==1 then
		if CanCastle() then
			local mytargetweight =0
			local ownertargetweight =0
			for k,v in pairs(Targets) do 
				if v[2]==1 then
					mytargetweight=mytargetweight+GetTact(TACT_WEIGHT,k)
				elseif v[2]==2 then
					if GetV(V_TARGET,k)==OwnerID then
						ownertargetweight=ownertargetweight+GetTact(TACT_WEIGHT,k)
					end
				end
			end
			if CastleDefendThreshold <= ownertargetweight and ownertargetweight > mytargetweight then
				DoSkill(HAMI_CASTLE,5,MyID)
			end
		end
	end
	if MyHomunType==BAYERI and UseDamageDanger==1 and not IsAutoSelfBuffSuppressed(MH_STEINWAND, MyID) and InDanger(MyID)==1 then
		local wandlevel = BayeriSteinWandLevel or SkillList[BAYERI][MH_STEINWAND]
		if wandlevel ~= nil and AutoSkillTimeout < GetTick() and IsSkillReady(MH_STEINWAND) and GetSkillInfo(MH_STEINWAND,3,wandlevel) < GetV(V_SP,MyID) then
			DoSkill(MH_STEINWAND,wandlevel,MyID)
			if TraceAIEnabled ~= 0 then TraceAI("DamageDanger: Stein Wand") end
			return
		end
	end
	local object = SelectEnemy(GetEnemyList(MyID,-2))
	if (object~=0 and object ~= MyEnemy and MyState~=FOLLOW_ST) then
		MyEnemy=object
		MyState=CHASE_ST
		if TraceAIEnabled ~= 0 then TraceAI("RESCUE ACTIVATED - Targeting "..object) end
	end
	-- New in 1.51 - specialized cast react tactics. 
	for k,v in pairs(Targets) do
		if v[2]==1 or v[2] == 2 then
			local tactcast= GetTact(TACT_CAST,k)
			if tactcast > CAST_REACT then
				local skill,level=0,0
				if tactcast > 1000 then
					for ii,vv in ipairs(GetTargetedSkills()) do
						if vv[2]==tactcast and vv[3]~=0 and vv[3]~=nil then
							skill=vv[2]
							level=vv[3]
							break
						end
					end
				else -- generic skill response. 
					for ii,vv in ipairs(GetTargetedSkills()) do
						if tactcast==9 and vv[2]~=0 and vv[3]~=0 and vv[3] ~=nil then
							skill=vv[2]
							level=vv[3]
							break
						elseif
							tactcast==vv[1]-10 and vv[2]~=0 and vv[3]~=0 and vv[3] ~=nil then
							skill=vv[2]
							level=vv[3]
							break
						end
					end
				end
				if skill~=0 then
					MySkill=skill
					MySkillLevel=level
					MyEnemy=k
					MyState=SKILL_OBJECT_CMD_ST
					if TraceAIEnabled ~= 0 then TraceAI("CAST_REACT_(skill) being enabled against target"..k.." with tactic "..tactcast.." with "..FormatSkill(skill,level)) end
					break
				end
			elseif tactcast == CAST_REACT_STIEN then
				if MyHomunType==BAYERI and not IsAutoSelfBuffSuppressed(MH_STEINWAND, MyID) then
					local wandlevel = BayeriSteinWandLevel or SkillList[BAYERI][MH_STEINWAND]
					if AutoSkillTimeout < GetTick() and IsSkillReady(MH_STEINWAND) and GetSkillInfo(MH_STEINWAND,3,wandlevel) < GetV(V_SP,MyID) then
						DoSkill(MH_STEINWAND,wandlevel,MyID)
						if TraceAIEnabled ~= 0 then TraceAI("CAST_REACT_STIEN being enabled against target"..k.." with tactic "..tactcast) end
					
						return
					end
				end
			elseif tactcast == CAST_REACT_CASTLE then
				if GetHomunBaseType(MyID)==AMISTR and v[2]==2 then
					if CanCastle() then
						DoSkill(HAMI_CASTLE,5,MyID)
						if TraceAIEnabled ~= 0 then TraceAI("CAST_REACT_CASTLE being enabled against target"..k.." with tactic "..tactcast) end
						return
					end
				end
			end
		end
	end

	if MyState~=PROVOKE_ST then
		if DoAutoBuffs(3) ~= 1 then
			logappend("AAI_ASAP","ASAP BUFF "..MyState)
			if MyState==PROVOKE_ST then --if we're looking at a targeted buff, this means it's an ASAP poison mist, painkiller, or lava slide
				MyASAPBuffs[1]=MyPSkill
			end
			return
		end
	end
	-- Check to see if mercenary should activate kiting routine
	if ((KiteMonsters==1 and (KiteOK(MyID)==1 or ForceKite == 1)) or HPPercent(MyID) < FleeHP or InDanger(MyID)==1) then
		local x,y=GetV(V_POSITION,MyID)
		if ((x==KiteDestX and y==KiteDestY) or (KiteDestX==0 and KiteDestY==0)) then
			local actors = GetActors()
			kitecalled=0
			for i,v in ipairs(actors) do
				if (IsMonster(v)==1 and IsFriendOrSelf(v)==0 and GetV(V_MOTION,v) ~= MOTION_DEAD) then
					local target=GetV(V_TARGET,v)
					local tact = GetTact(TACT_KITE,v)
					-- KiteParanoid: also kite a monster that is not on us yet (kite before being
					-- attacked), with KiteParanoidThreshold instead of KiteThreshold
					if ((IsFriendOrSelf(target)==1 and tact==1) or tact==2 or (KiteParanoid==1 and tact==1)) then
						local threshold
						if (IsFriend(target)==1 or target==MyID) then
							threshold=KiteThreshold
						else
							threshold=KiteParanoidThreshold
						end
						threshold=KiteThresholdFor(v,threshold)
						local kitedist=GetDistanceA(MyID,v)
						if (threshold ~= nil and kitedist <= threshold) then
							if TraceAIEnabled ~= 0 then TraceAI("Enemies close to me, start kite routine. ") end
							DoKiteAdjust(MyID,v,KiteByRange==1 and (threshold-kitedist+1) or nil)
							kitecalled=1
							break
						end
					end
				end
			end
			if (kitecalled == 0) then
				KiteDestX,KiteDestY=0,0
			end
		else
			Move(myid,KiteDestX,KiteDestY)
		end
	end 
	--Stienwand autocast on tele stuff
	if GetTick() < SteinWandPauseTime then
		return
	end
	if UseSteinWandTele ==1 and MyHomunType==BAYERI and not IsAutoSelfBuffSuppressed(MH_STEINWAND, MyID) then
		if SteinWandPauseTime == 0 and IsSkillReady(MH_STEINWAND) then
			DoSkill(MH_STEINWAND,BayeriSteinWandLevel,MyID)
			-- like the buff path: retry after the reuse delay, the wall breaks long before [8] ends
			SteinWandTimeout=AutoSkillCastTimeout+GetSkillInfo(MH_STEINWAND,9,BayeriSteinWandLevel)
			SteinWandPauseTime=SteinWandTelePause+GetTick()
			return
		end
	end
	--###STATE PROCESSES###
	--TraceAI("SP tracking: Time: "..GetTick().." last moved: "..LastMovedTime.." last sp time "..LastSPTime)
	if (LagReduction) then
		if LagReductionCD > 0 then
			LagReductionCD=LagReductionCD-1
		end
	end
 	if LagReductionCD > 0 then
 		if TraceAIEnabled ~= 0 then TraceAI("Skipping state functions due to aggressive lag reduction") end
 	elseif (MyState == IDLE_ST) then
		OnIDLE_ST ()
	elseif (MyState == CHASE_ST) then					
		OnCHASE_ST ()
	elseif (MyState == ATTACK_ST) then
		OnATTACK_ST ()
	elseif (MyState == FOLLOW_ST) then
		OnFOLLOW_ST ()
	elseif (MyState == MOVE_CMD_ST) then
		OnMOVE_CMD_ST ()
	elseif (MyState == ATTACK_AREA_CMD_ST) then
		OnATTACK_AREA_CMD_ST ()
	elseif (MyState == PATROL_CMD_ST) then
		OnPATROL_CMD_ST ()
	elseif (MyState == HOLD_CMD_ST) then
		OnHOLD_CMD_ST ()
	elseif (MyState == SKILL_OBJECT_CMD_ST) then
		OnSKILL_OBJECT_CMD_ST ()
	elseif (MyState == SKILL_AREA_CMD_ST) then
		OnSKILL_AREA_CMD_ST ()
	elseif (MyState == FOLLOW_CMD_ST) then
		OnFOLLOW_CMD_ST ()
	elseif (MyState == IDLEWALK_ST) then
		OnIDLEWALK_ST ()
	elseif (MyState == ORBITWALK_ST and OnORBITWALK_ST ~= nil) then
		OnORBITWALK_ST()
	elseif (MyState == REST_ST) then
		OnREST_ST()
	elseif (MyState == TANKCHASE_ST) then
		OnTANKCHASE_ST()
	elseif (MyState == TANK_ST) then
		OnTANK_ST()
	elseif (MyState == PROVOKE_ST) then
		OnPROVOKE_ST()
	elseif (MyState == FRIEND_CROSS_ST) then
		OnFRIEND_CROSS_ST()
	elseif (MyState == FRIEND_CIRCLE_ST) then
		OnFRIEND_CIRCLE_ST()
	else
		if NewState(MyState)==-1 then  
			if TraceAIEnabled ~= 0 then TraceAI("Invalid State: "..MyState.." -> IDLE_ST") end
			logappend("AAI_ERROR","MyState set to invalid state: "..MyState)
			MyState=IDLE_ST
		end
	end
	if (LagReduction) then
		modtwroSend()
	end
	OnAIEnd()
end
