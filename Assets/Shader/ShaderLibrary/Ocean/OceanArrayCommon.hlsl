#ifndef OCEAN_ARRAY_COMMON_INCLUDED
#define OCEAN_ARRAY_COMMON_INCLUDED

#include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"

// ============================================================
// 顶点位移共享变量 (Forward / WaterMask Pass 都要用)
//   - 决定顶点位置的量必须集中放这里, 保证多个 Pass 的水面几何完全一致
// ============================================================
half _PosUVScale;

TEXTURE2D_ARRAY(_DispTexArray);
SAMPLER(sampler_DispTexArray);
half _DispPow;
half _MaxAmplitude;

TEXTURE2D_ARRAY(_NormalTexArray);
SAMPLER(sampler_NormalTexArray);
half _NormalScale;

half4 _DistanceParam;
#define _DistanceScale _DistanceParam.x
#define _DistanceClip  _DistanceParam.y

// 序列帧播放 (由外部 C# 更新)
float _TimeX;
half  _FrameRate;
int   _FrameCount;

// ============================================================
// 共享结构体
// ============================================================
struct OceanAttributes
{
    float4 positionOS : POSITION;
    float3 normalOS   : NORMAL;
    float4 tangentOS  : TANGENT;
};

// 顶点位移后的中间结果 (供 Pass 组装自己的 v2f)
struct OceanVertexBase
{
    float3 positionWS;      // 位移后世界坐标
    float3 waveParam;       // x:波高(供SSS)  y:cusp浪尖  z:distanceBlend
    float2 posUV;           // 世界 UV (供后续 normal / bump / foam 采样复用)
    float  frameIndex;      // 当前序列帧索引
};

// ============================================================
// vert helper: 序列帧索引 + posUV + 位移 + 波高
// (Forward / WaterMask 都调用, 保证水面几何 & 波高数据一致)
// ============================================================
OceanVertexBase ComputeOceanDisplacement(float3 positionOS)
{
    OceanVertexBase o;

    float3 positionWS = TransformObjectToWorld(positionOS);

    float  frameIndex = fmod(_TimeX * _FrameRate, _FrameCount);
    float2 posUV      = (positionWS.zx - 1000.0) / _PosUVScale; // 偏移 1000, 防止 (0,0) 处采样重复

    float2 dispUV = posUV;
    dispUV.y = 1.0 - dispUV.y; // Houdini 导出翻转

    float distanceBlend = 1.0 - saturate(length(_WorldSpaceCameraPos.xz - positionWS.xz) * _DistanceScale - _DistanceClip);

    float4 dispTex = SAMPLE_TEXTURE2D_ARRAY_LOD(_DispTexArray, sampler_DispTexArray, dispUV, frameIndex, 0);
    positionWS += dispTex.xyz * _DispPow * distanceBlend;

    o.positionWS  = positionWS;
    o.waveParam.x = max(0.01, (dispTex.y * 0.5 + _MaxAmplitude / 2.0) * _DispPow) * distanceBlend; // 波高: 映射回 0-1 再乘位移倍数, 给 SSS 用
    o.waveParam.y = dispTex.w * distanceBlend;   // cusp 浪尖 -> foam
    o.waveParam.z = distanceBlend;
    o.posUV       = posUV;
    o.frameIndex  = frameIndex;
    return o;
}

// ============================================================
// vert helper: TBN + Normal Array 采样 + 距离淡化 (仅 Forward Pass 用)
// ============================================================
void ComputeOceanNormalWS(
    float3 normalOS, float4 tangentOS,
    float2 posUV, float frameIndex, float distanceBlend,
    out float3 normalWS, out float3 tangentWS, out float3 bitangentWS)
{
    float3 nWS_raw = TransformObjectToWorldNormal(normalOS);
    float  sgn     = tangentOS.w * GetOddNegativeScale();
    tangentWS      = TransformObjectToWorldDir(tangentOS.xyz);
    bitangentWS    = cross(nWS_raw, tangentWS) * sgn;

    half3x3 tangentToWorld = half3x3(tangentWS, bitangentWS, nWS_raw);

    float4 normalTex = SAMPLE_TEXTURE2D_ARRAY_LOD(_NormalTexArray, sampler_NormalTexArray, posUV, frameIndex, 0);
    float3 normalTS  = normalTex.xyz;
    normalTS.xy    *= _NormalScale;

    float3 nWS_disp = TransformTangentToWorld(normalTS, tangentToWorld);
    normalWS        = lerp(float3(0, 1, 0), normalize(nWS_disp), distanceBlend); // 远处渐渐拉平, 避免 UV 缩放引起法线错乱
}

#endif // OCEAN_ARRAY_COMMON_INCLUDED
