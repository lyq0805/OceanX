#ifndef OCEAN_SUPPORT
#define OCEAN_SUPPORT

#include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"

float Random(int seed)
{           
    return frac(sin(dot(float2(seed,2), float2(12.9898, 78.233))) ) * 2 - 1;
}

half _WaveSpeed;
half2 _WaveDirection;
half _WavelengthMax;
half _WavelengthMin;
half _WavesteepnessMax;
half _WavesteepnessMin;
float _RandomDirection;

int _WaveCount;

struct Gerstner
{
    float3 positionWS;
    float3 binormal;
    float3 tangent;
};

Gerstner GerstnerWave(float3 positionWS)
{
    Gerstner gerstner;

    float3 P;
    float3 B;
    float3 T;


    for (int i = 0; i < _WaveCount; i++)
    {
        float step = (float) i / (float) _WaveCount;

        float2 d = float2(Random(i),Random(2*i));
        d = normalize(lerp(normalize(_WaveDirection.xy), d, _RandomDirection));

        float wavelength = lerp(_WavelengthMax, _WavelengthMin, step);
        float steepness = lerp(_WavesteepnessMax, _WavesteepnessMin, step)/_WaveCount;

        float k = 2 * PI / wavelength;
        float g = 9.81f;
        float w = sqrt(g * k);
        float a = steepness / k;
        float2 wavevector = k * d;
        float value = dot(wavevector, positionWS.xz) - w * _Time.y * _WaveSpeed;

        P.x += d.x * a * cos(value);
        P.z += d.y * a * cos(value);
        P.y += a * sin(value);

        T.x += d.x * d.x * k * a * -sin(value);
        T.y += d.x * k * a * cos(value);
        T.z += d.x * d.y * k * a * -sin(value);

        B.x += d.x * d.y * k * a * -sin(value);
        B.y += d.y * k * a * cos(value);
        B.z += d.y * d.y * k * a * -sin(value);
    }
    gerstner.positionWS.x = positionWS.x + P.x;
    gerstner.positionWS.y = positionWS.y + P.y;
    gerstner.positionWS.z = positionWS.z + P.z;
    gerstner.tangent = float3(1 + T.x, T.y, T.z);
    gerstner.binormal = float3(B.x,B.y,1 + B.z);

    return gerstner;
    
}

#endif