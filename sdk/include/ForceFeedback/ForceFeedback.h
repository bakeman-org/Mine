/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFUUID.h>
#include <IOKit/IOKitLib.h>
typedef int32_t HRESULT,LONG;
typedef uint32_t DWORD,FFEffectParameterFlag,FFEffectStartFlag;
typedef struct MineFFDevice *FFDeviceObjectReference;
typedef struct MineFFEffect *FFEffectObjectReference;
typedef struct FFCONSTANTFORCE {LONG lMagnitude;} FFCONSTANTFORCE;
typedef struct FFRAMPFORCE {LONG lStart,lEnd;} FFRAMPFORCE;
typedef struct FFPERIODIC {DWORD dwMagnitude;LONG lOffset;DWORD dwPhase,dwPeriod;} FFPERIODIC;
typedef struct FFENVELOPE {DWORD dwSize,dwAttackLevel,dwAttackTime,dwFadeLevel,dwFadeTime;} FFENVELOPE;
typedef struct FFEFFECT {DWORD dwSize,dwFlags,dwDuration,dwSamplePeriod,dwGain,dwTriggerButton,dwTriggerRepeatInterval,cAxes;
    DWORD *rgdwAxes;LONG *rglDirection;FFENVELOPE *lpEnvelope;DWORD cbTypeSpecificParams;void *lpvTypeSpecificParams;DWORD dwStartDelay;} FFEFFECT;
typedef struct FFVersion {uint8_t majorRev,minorAndBugRev,stage,nonRelRev;} FFVersion;
typedef struct FFCAPABILITIES {FFVersion ffSpecVer;uint32_t supportedEffects,emulatedEffects,subType,numFfAxes;uint8_t ffAxes[32];
    uint32_t storageCapacity,playbackCapacity;FFVersion firmwareVer,hardwareVer,driverVer;} FFCAPABILITIES;
#define FF_OK 0
#define FFERR_INVALIDPARAM ((HRESULT)0x80070057)
#define FFERR_UNSUPPORTED ((HRESULT)0x80004001)
#define FFERR_EFFECTTYPENOTSUPPORTED ((HRESULT)0x80040306)
#define FFERR_NOTDOWNLOADED ((HRESULT)0x80040203)
#define FFERR_DEVICEFULL ((HRESULT)0x80040201)
#define FFERR_UNPLUGGED ((HRESULT)0x80040209)
enum {FFEFF_OBJECTOFFSETS=2,FFEFF_CARTESIAN=16,FFEFF_POLAR=32,FFEFF_SPHERICAL=64, FFJOFS_X=0,FFJOFS_Y=4};
enum {FFEP_DURATION=1,FFEP_SAMPLEPERIOD=2,FFEP_GAIN=4,FFEP_TRIGGERBUTTON=8,FFEP_TRIGGERREPEATINTERVAL=16,
      FFEP_AXES=32,FFEP_DIRECTION=64,FFEP_ENVELOPE=128,FFEP_TYPESPECIFICPARAMS=256,FFEP_STARTDELAY=512,FFEP_ALLPARAMS=1023,
      FFEP_START=0x20000000,FFEP_NORESTART=0x40000000,FFEP_NODOWNLOAD=0x80000000};
enum {FFES_SOLO=1,FFES_NODOWNLOAD=0x80000000};
#define MINE_FF_UUID(n) CFUUIDGetConstantUUIDWithBytes(NULL,0xe5,0x59,0xc4,n,0xc5,0xcd,0x11,0xd6,0x8a,0x1c,0,3,0x93,0x53,0xbd,0)
#define kFFEffectType_ConstantForce_ID MINE_FF_UUID(0x60)
#define kFFEffectType_RampForce_ID MINE_FF_UUID(0x61)
#define kFFEffectType_Square_ID MINE_FF_UUID(0x62)
#define kFFEffectType_Sine_ID MINE_FF_UUID(0x63)
#define kFFEffectType_Triangle_ID MINE_FF_UUID(0x64)
#define kFFEffectType_SawtoothUp_ID MINE_FF_UUID(0x65)
#define kFFEffectType_SawtoothDown_ID MINE_FF_UUID(0x66)
CF_EXTERN_C_BEGIN
HRESULT FFIsForceFeedback(io_service_t);
HRESULT FFCreateDevice(io_service_t,FFDeviceObjectReference *);
HRESULT FFReleaseDevice(FFDeviceObjectReference);
HRESULT FFDeviceGetForceFeedbackCapabilities(FFDeviceObjectReference,FFCAPABILITIES *);
HRESULT FFDeviceCreateEffect(FFDeviceObjectReference,CFUUIDRef,FFEFFECT *,FFEffectObjectReference *);
HRESULT FFDeviceReleaseEffect(FFDeviceObjectReference,FFEffectObjectReference);
HRESULT FFEffectSetParameters(FFEffectObjectReference,FFEFFECT *,FFEffectParameterFlag);
HRESULT FFEffectStart(FFEffectObjectReference,uint32_t,FFEffectStartFlag);
HRESULT FFEffectStop(FFEffectObjectReference);
CF_EXTERN_C_END
