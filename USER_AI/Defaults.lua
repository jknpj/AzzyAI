---------------------------
--DO NOT MODIFY THIS FILE--
---------------------------
--TO CHANGE AI BEHAVIOR  --
--USE THE H_Config OR    --
--OR M_Config FILES      --
---------------------------
--THIS FILE PREVENTS     --
--DAMAGED, CORRUPTED OR  --
--MISSING CONFIG FILES   --
--FROM CRASHING          --
--THE CLIENT.		 --
---------------------------
MyTact={}
MyPVPTact={}

-- Basic Options
AggroHP                  = 60
AggroSP                  = 0
OldHomunType			= 3
-- Set after the first successful base type detection (Homunculus S only); see GetDetectedHomunType.
DetectedOldHomunType = nil
NextHomunTypeProbe = 0
UseSkillOnly			=-1 
UseAttackSkill			=1
OpportunisticTargeting  =0
DoNotChase				=0
UseDanceAttack			=0
SuperPassive			=0
PVPmode					=0
UseIdleWalk				=0
IdleWalkDistance		=3
UseCastleRoute			=0
RelativeRoute			=1
UseCastleDefend			=0
CastleDefendThreshold	=4
AutoDetectPlant			=1
FleeHP					=0
UseDamageDanger			=0
DamageDangerDrop		=30
DamageDangerHP			=60
DanceMinSP				=0
ChaseSPPause 			= 0
ChaseSPPauseSP 			= -80
ChaseSPPauseTime 		= 3000
RescueOwnerLowHP		=0
AoEFixedLevel		=1
LiveMobID=0

UseBlessingOwner		= 1
UseBlessingSelf			= 0
UseIncAgiSelf			= 0
UseIncAgiOwner			= 1
UseKyrieSelf			= 0
UseKyrieOwner			= 0
-- Attack skill options
AttackSkillReserveSP  = 0 
AutoMobMode			=1 
AutoMobCount		=5
AutoComboMode		=1
AutoComboSpheres	=1
UseAutoPushback		=0
AutoPushbackThreshold		=2
UseHomunSSkillChase 		= 1
UseHomunSSkillAttack 		= 1 
UseVanilCaprice 		= 1
-- 1 = Filir uses Moonlight as its attack skill; 0 = normal attacks only.
UseFilirMoon		=1
-- 1 = Vanilmirth may use Self Destruct (it kills the homunculus). Off by default.
UseVanilSelfDestruct		=0
AutoSkillDelay          	= 400 
AoEMaximizeTargets					=  0
CastTimeRatio				= .5
UseEiraXenoSlasher			=0 
EiraXenoSlasherLevel		=4 
UseEiraEraseCutter			=1
EiraEraseCutterLevel		=4 
UseEiraSilentBreeze		= 0
EiraSilentBreezeLevel	=5 
UseBayeriStahlHorn			=1
BayeriStahlHornLevel		=5
UseBayeriHailegeStar		=1
BayeriHailegeStarLevel		=5
UseBayeriSteinWand			=0
BayeriSteinWandLevel		=5
UseSteinWandSelfMob			=2
UseSteinWandOwnerMob		=2
UseSteinWandTele			=0 
SteinWandTelePause 			=3000
UseSeraParalyze				=1
SeraParalyzeLevel			=5
UseSeraPoisonMist			=0 
SeraPoisonMistLevel			=5
UseSeraCallLegion			=1 
SeraCallLegionLevel			=5
UseEleanorSonicClaw			=1
EleanorSonicClawLevel		=5
EleanorSilverveinLevel		=5
EleanorMidnightLevel		=5
UseEleanorTinderBreaker		=1
UseDieterLavaSlide			=1 
DieterLavaSlideLevel		=10
-- 0 = cast Poison Mist / Lava Slide as attack skills; other values use them as AoE buffs
PoisonMistMode				=0
LavaSlideMode				=0
UseDieterVolcanicAsh		=0
-- 1 = Dieter also casts Volcanic Ash as an attack skill (needs UseDieterVolcanicAsh = 1 and skills allowed by the tactics), without needing the debuff tactic
UseDieterAshAsAttack		=0
AshMaximizeTargets			=0
HealOwnerBreeze				=0
PainkillerFriends			=0
PainkillerFriendsSave		=0
EleanorDoNotSwitchMode		=0

-- Monster database (MobInfo.lua)
UseMobInfo					=1	-- 0 = ignore the monster database
SkillElementMinRate			=50	-- skip attack skills that would do less than this % because of the target's element
PlantSkills					=0	-- 1 = also use skills on plants (they take 1 damage from everything)
BossAggro					=1	-- 0 = tactics decide, 1 = only react to MVPs, 2 = only react to any boss
AttackMVPs					=0	-- 1 = MVPs are always attacked (react tactics become attack ones); wins over BossAggro
AttackOnlyMVPs				=0	-- 1 = other monsters only get a reaction, 2 = other monsters are ignored (needs UseMobInfo)
TargetPriority				=0	-- 1 = among equal tactics: attackers first, plants last, targets your skills can hurt, biggest AoE cluster, then closest

--Autobuff options
SuppressSelfBuffsInSafeMaps = 0
-- NPC sprite/class IDs, optionally pinned to coordinates: "123@100:200, 456".
-- Empty by default. These are GetV(V_HOMUNTYPE, npc), not runtime actor IDs.
SafeMapNPCs = ""
UseDefensiveBuff		=1
UseOffensiveBuff		=1 
UseProvokeOwner     =0
DefensiveBuffOwnerMobbed	=0
DefensiveBuffOwnerHP		=80
UseProvokeSelf		=0
UseSacrificeOwner   =0
UseAutoMag			=0
UseAutoSight        =1
LifEscapeLevel  =5
FilirFlitLevel  =1
FilirAccelLevel =1
AmiBulwarkLevel =5
UseSeraPainkiller = 0

UseBayeriAngriffModus	=0
UseBayeriGoldenPherze	=0
UseDieterMagmaFlow	=0
UseDieterGraniticArmor	=0
UseDieterPyroclastic	=0
DieterPyroclasticLevel	=10
UseEiraOveredBoost		=0

--AutoHeal Options:
HealSelfHP		= 50 
HealOwnerHP              = 50 
UseAutoHeal              = 0 

FollowStayBack =1
-- Stay away from the owner (useful for instances: the owner has no gear and the homunculus tanks)
-- 0 = off. N = keep about N cells from the owner while idle (limited by the move bounds, which are
-- 9 while the owner moves and 14 while standing still)
StayAwayDistance =0
StayAwayHold =0	-- 1 = park at one spot and return to it after fights instead of following the owner
StationaryAggroDist 	=12
MobileAggroDist			=7
StationaryMoveBounds    =14
MobileMoveBounds		=14 -- same as stationary: chase as far while walking; lower it if it gets left behind
DoNotUseRest =0
RestXOff		=0
RestYOff		=-2	
AoEReserveSP=0

-- 1 = a monster you ordered the homunculus to attack is chased and fought until it dies or you give
-- another order, even when the owner walks away (move bounds ignored for that monster only);
-- 0 = give up when it leaves the move bounds
CommandedFightStay       = 1
MoveSticky               = 0
MoveStickyFight          = 0

--Kiting options:
KiteMonsters 				=0
KiteBounds               = 10 
KiteStep                 = 5
KiteParanoidStep         = 2
KiteThreshold            = 3
KiteParanoidThreshold    = 2
KiteParanoid             = 0 
KiteByRange				= 0	-- 1 = kite by the monster's real attack range (needs UseMobInfo): earlier from archers, only inside range for immobile ones

--Standby Behavior:
DefendStandby            = 0 
StickyStandby            = 1 

--Advanced Timing settings 
SpawnDelay               = 1000
AutoSkillDelay		= 400
-- Most times an offensive skill is used on one target (0 = no limit); the tactic can lower it
AutoSkillLimit		= 0
ChaseGiveUp              = 6
AttackGiveUp		=10 
FollowTryPanic		=3 
SphereTrackFactor	=2 -- Eleanor: hits counted per spirit sphere (the server gives one per 2 hits on average)
SphereTrackInterval     = 800 -- minimum ms between estimated fighting-style hits
EleanorComboGap         = 500 -- Eleanor: ms to wait before each combo follow-up
EleanorComboDance       = 1 -- Eleanor: 1 = keep dancing between combo skills to cancel animations
CastInterruptLimit      = 3 -- confirmed offensive cast interruptions before a pause; 0 disables
CastInterruptPause      = 5000 -- temporary per-skill pause in ms
CastInterruptUnconfirmed = 0 -- also count offensive failures without visible casting; may include refusals

--Berserk Settings:
UseBerserkMobbed         = 0
UseBerserkSkill          = 0
UseBerserkAttack         = 0
Berserk_SkillAlways      = 0
Berserk_Dance            = 0
Berserk_IgnoreMinSP      = 0
Berserk_ComboAlways      = 0

--Misc settings:
StandbyFriending         = 1  
MirAIFriending           = 1  
UseAvoid		 = 0  
TankMonsterLimit	= 4
AttackTimeLimit		= 0
AggressiveRelogTracking = 0
AggressiveRelogPath = "./AI/USER_AI/"
ConfigPath = "./AI/USER_AI/"
AttackLastFullSP = 0

DoNotChase 		=0
KSMercHomun		=0
AssumeHomun		=1
UseAutoPushback		=0
AutoPushbackThreshold	=2
NewAutoFriend		=1
SkillObjectCMDLimit = 12

FastChange_C2I		=1
FastChange_C2A		=1
FastChange_A2C		=1
FastChange_I2C		=0
FastChange_F2I		=0

FastChangeLimit		=1
AttackDebuffLimit	=1

-- 1 = on startup, disable skill options for skills the homunculus has not learned
-- and clamp configured levels to the learned level (see LintSkillOptions in AzzyUtil).
LintUserOptions		=1
-- 1 = believe the client's answer about which skill levels are learned.
-- 0 = treat it as a hint only (the official client answers it wrongly): skills are tried anyway.
-- -1 = automatic: 0 on the official server, 1 on private servers.
TrustSkillProbe		=-1
-- 1 = ask the client which skill levels are learned (probe) and adapt, the normal mode.
-- 0 = never probe: always request the level set in the options/preset, capped to the skill's
-- maximum for that homunculus, and never step it down when the server refuses. Use it on a
-- server whose probe answers cannot be trusted.
SkillLevelProbing	=1

-- SERVER_OFFICIAL (0) or SERVER_PRIVATE (1, rAthena/Hercules). Set it in H_Config/M_Config.
-- Also selects homunculus skill data: official = LATAM values, private = rAthena Renewal (see ServerSkillOverrides in H_SkillList).
ServerType		=SERVER_OFFICIAL
-- 1 = switch to SERVER_PRIVATE by itself on seeing a monster with an rAthena/Hercules ID
-- (110000000+); official monster IDs are far below that. Otherwise, with the wrong ServerType,
-- every monster looks like a player and the homunculus never attacks.
AutoDetectServerType	=1
-- Actor ID thresholds; filled by ApplyServerType() after the config is loaded
-- unless the config sets them explicitly.
MagicNumber		=nil
MagicNumber2		=nil
MagicNumber3		=nil



-- Homun S stuff




FriendAttack={}			--Set these to 1 to have homun attack 
				--the target of a friend/owner when the friend is:
FriendAttack[MOTION_ATTACK]=1	--Attacking normally
FriendAttack[MOTION_ATTACK2]=1	--Attacking normally
FriendAttack[MOTION_SKILL]=1	--Uses a skill (which has the normal skill animation)
FriendAttack[MOTION_CASTING]=1	--Is casting a skill with a casting time
FriendAttack[MOTION_TOSS]=0	--Uses SpearBoom/AidPot/other "throwing" things
FriendAttack[MOTION_BIGTOSS]=1	--Uses Acid Bomb
FriendAttack[MOTION_FULLBLAST]=1	--Uses Full Blast

AtkSkillList={MA_DOUBLE,MA_SHARPSHOOTING,ML_PIERCE,ML_SPIRALPIERCE,MS_BASH}
MobSkillList={MA_SHOWER,MA_SHARPSHOOTING,ML_BRANDISH,MS_MAGNUM,MS_BOWLINGBASH}
GuardSkillList={ML_AUTOGUARD,MS_PARRYING,MS_REFLECTSHIELD,ML_DEFENDER}
PushSkillList={MA_CHARGEARROW,MA_SKIDTRAP}
DebuffSkillList={MER_CRASH,MER_PROVOKE,MER_DECAGI,MA_SANDMAN,MA_FREEZINGTRAP,MER_LEXDIVINA}

BasicDebuffs={}
BasicDebuffs[MER_CRASH]=	1
BasicDebuffs[MER_LEXDIVINA]=	1
BasicDebuffs[MER_DECAGI]=	1
BasicDebuffs[MA_SANDMAN]=	1
BasicDebuffs[MA_FREEZINGTRAP]=	1

--Guard, Quicken, Mag, SOffensive, SDefensive, SOwnerBuff, Sight/under-owner-ground, style change, Provoke/Painkiller
-- Guard and Quicken retry once only: a refusal there is usually "buff still active" (the official server), which retrying can't fix.
SkillRetryLimit = {
  [1]=1, [2]=1, [3]=4, [4]=3, [5]=3, [6]=3, [7]=3, [8]=0, [9]=2, [10]=2, [11]=3, [12]=3, [13]=3
}
SkillRetryLimit[-1]=2 -- for atk skills

LogEnable={}
LogEnable["AAI_ERROR"]=1
LogEnable["AAI_SKILLFAIL"]=0
LogEnable["AAI_CLOSEST"]=0
LogEnable["AAI_Lag"]=0

-- New Homunculus S Skills Defaults
UseEiraTwisterCutter = 0
EiraTwisterCutterLevel = 10
UseEiraAbsoluteZephyr = 0
EiraAbsoluteZephyrLevel = 10
UseEleanorBlazingAndFurious = 0
EleanorBlazingAndFuriousLevel = 10
UseEleanorTheOneFighterRises = 0
EleanorTheOneFighterRisesLevel = 10
UseSeraToxinOfMandara = 0
SeraToxinOfMandaraLevel = 10
UseSeraNeedleStinger = 0
SeraNeedleStingerLevel = 10
UseBayeriGlanzenSpies = 0
BayeriGlanzenSpiesLevel = 10
UseBayeriHeiligePferd = 0
BayeriHeiligePferdLevel = 10
UseBayeriGoldeneTone = 0
BayeriGoldeneToneLevel = 10
UseDieterTempering = 0
UseDieterBlastForge = 0
-- Light of Regenerate: if the owner dies while it is active, the Eira sacrifices itself to
-- resurrect them. Needs Loyal intimacy and drops it on every cast, so it is off by default.
UseEiraLightOfRegene = 0
EiraLightOfRegeneLevel = 5
EiraLightOfRegeneOwnerHP = 100

-- New Eleanor Defaults
UseEleanorTinderBreaker		=1
EleanorTinderBreakerLevel	=5
UseEleanorCBC				=1
EleanorCBCLevel				=5
UseEleanorEQC				=1
EleanorEQCLevel				=5
-- New Amistr Defaults
AllowBloodlust            	=0
AllowSBR44					=0
