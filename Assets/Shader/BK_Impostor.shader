Shader "BK/Impostor"
{
    Properties
    {
        // ── 主图 ──
        [Header(Main Maps)][Space(10)]
        _MainColor("主色 (a=ColorVariation 混合范围)", Color) = (1,1,1,1)
        _Diffuse("Diffuse (a=Opacity)", 2D) = "white" {}
        _Normal("Normal", 2D) = "bump" {}
        _Mask("Mask (G=Occlusion, B=ColorVar Mask)", 2D) = "white" {}

        // ── 颜色梯度 ──
        [Space(10)][Header(Gradient)][Space(10)]
        _GradientColor("梯度色", Color) = (1,1,1,1)
        [Toggle(_INVERTGRADIENT_ON)] _InvertGradient("反转梯度", Float) = 0
        // _GradientParam: x=Falloff y=Position z=未用 w=未用
        _GradientParam("Gradient (Falloff, Position, _, _)", Vector) = (2, 0.5, 0, 0)

        // ── 颜色变化 ──
        [Space(10)][Header(Color Variation)][Space(10)]
        _ColorVariation("变化色", Color) = (1,0,0,0)
        _ColorVariationNoise("Noise", 2D) = "white" {}
        // _ColorVariationParam: x=Power y=NoiseScale z=未用 w=未用
        _ColorVariationParam("ColorVar (Power, NoiseScale, _, _)", Vector) = (1, 0.5, 0, 0)

        // ── 风 (本地) ──
        [Space(10)][Header(Wind Local)][Space(10)]
        // _WindLocalParam: x=Multiplier y=TrunkPos z=TrunkContrast w=未用
        _WindLocalParam("Wind (Multiplier, TrunkPos, TrunkContrast, _)", Vector) = (1, 0, 10, 0)

        // ── HideSides + Cutoff + Occlusion + NormalPower ──
        [Space(10)][Header(Hide Sides)][Space(10)]
        [Toggle(_HIDESIDES_ON)] _HideSides("启用 HideSides Dither", Float) = 0
        // _HideParam: x=HidePower y=Cutoff z=OccPower w=NormalPower
        _HideParam("Hide (Power, Cutoff, OccPower, NormalPower)", Vector) = (2.5, 0.5, 0, 1)

        // ── Translucency (叶片次表面散射近似) ──
        [Space(10)][Header(Translucency)][Space(10)]
        // _TransParam0: x=Strength y=NormDist z=Scattering w=Direct
        _TransParam0("Trans0 (Strength, NormDist, Scatter, Direct)", Vector) = (1, 0.1, 2, 1)
        // _TransParam1: x=Ambient y=Shadow zw=未用
        _TransParam1("Trans1 (Ambient, Shadow, _, _)", Vector) = (0.2, 0.9, 0, 0)

        // ── 渲染状态 (GUI 基础设置组使用) ──
        [Enum(UnityEngine.Rendering.CullMode)] _CullMode("剔除模式", Float) = 2
        [Enum(Opaque,0,Transparent,1,AlphaTest,2,Custom,3)] _BlendMode("混合模式", Float) = 2
        [Toggle] _ZWrite("深度写入", Float) = 1
        [Enum(UnityEngine.Rendering.CompareFunction)] _ZTest("深度测试", Float) = 4
        [Enum(UnityEngine.Rendering.BlendMode)] _SrcMode("源混合", Float) = 1   //One
        [Enum(UnityEngine.Rendering.BlendMode)] _DstMode("目标混合", Float) = 0  //Zero

        [Enum(UnityEngine.Rendering.ColorWriteMask)] _ColorMask("ColorMask", Float) = 15
        [Enum(UnityEngine.Rendering.CompareFunction)] _StencilComp("StencilComp", Float) = 8 //Always
        [Enum(UnityEngine.Rendering.StencilOp)] _StencilPass("StencilPass", Float) = 0
        _StencilRef("StencilRef", Int) = 0
        [Toggle] _ShowAdvanced("显示高级设置", Float) = 0
    }

    SubShader
    {
        Tags
        {
            "RenderType"      = "TransparentCutout"
            "RenderPipeline"  = "UniversalPipeline"
            "Queue"           = "Geometry+450"
            "IgnoreProjector" = "True"
        }
        LOD 100

        HLSLINCLUDE
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"

        // —— Vector4 打包 + #define 还原语义 ——
        CBUFFER_START(UnityPerMaterial)
            float4 _Diffuse_ST;
            float4 _Normal_ST;
            float4 _Mask_ST;
            float4 _ColorVariationNoise_ST;

            half4  _MainColor;
            half4  _GradientColor;
            half4  _ColorVariation;

            float4 _GradientParam;
            #define _GradientFalloff       _GradientParam.x   // 梯度斜率, >0
            #define _GradientPosition      _GradientParam.y   // 梯度中点 0..1
            // zw = 未用

            float4 _ColorVariationParam;
            #define _ColorVariationPower   _ColorVariationParam.x  // 变色强度 0..1
            #define _NoiseScale            _ColorVariationParam.y  // 世界缩放 (frag 内除 100)
            // zw = 未用

            float4 _WindLocalParam;
            #define _WindMultiplier        _WindLocalParam.x   // 本地风强度
            #define _WindTrunkPosition     _WindLocalParam.y   // 树干刚度 (pow)
            #define _WindTrunkContrast     _WindLocalParam.z   // 树干对比度
            // w = 未用

            float4 _HideParam;
            #define _HidePower             _HideParam.x        // 边缘 dither 强度
            #define _Cutoff                _HideParam.y        // AlphaTest 阈值
            #define _VertexOcclusionPower  _HideParam.z        // 顶点遮蔽 pow 指数
            #define _NormalPower           _HideParam.w        // 法线贴图强度 0..1

            float4 _TransParam0;
            #define _Translucency          _TransParam0.x      // SSS 总强度
            #define _TransNormalDistortion _TransParam0.y      // 法线扰动光向
            #define _TransScattering       _TransParam0.z      // 散射衰减
            #define _TransDirect           _TransParam0.w      // 直接光贡献

            float4 _TransParam1;
            #define _TransAmbient          _TransParam1.x      // 间接光贡献
            #define _TransShadow           _TransParam1.y      // 阴影对透光的影响
            // zw = 未用
        CBUFFER_END

        // —— Global 风系统参数 (由外部 C# Shader.SetGlobalFloat 注入, 不属于材质 cbuffer) ——
        float WindSpeed;
        float WindPower;
        float WindBurstsSpeed;
        float WindBurstsScale;
        float WindBurstsPower;

        TEXTURE2D(_Diffuse);             SAMPLER(sampler_Diffuse);
        TEXTURE2D(_Normal);              SAMPLER(sampler_Normal);
        TEXTURE2D(_Mask);                SAMPLER(sampler_Mask);
        TEXTURE2D(_ColorVariationNoise); SAMPLER(sampler_ColorVariationNoise);

        // ───────────── 工具函数 ─────────────

        // Simplex Noise 2D (内联自 ASE BK_Wind)
        float3 SnoiseMod289_3(float3 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
        float2 SnoiseMod289_2(float2 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
        float3 SnoisePermute(float3 x)  { return SnoiseMod289_3(((x * 34.0) + 1.0) * x); }
        float Snoise2D(float2 v)
        {
            const float4 C = float4(0.211324865405187, 0.366025403784439, -0.577350269189626, 0.024390243902439);
            float2 vi  = floor(v + dot(v, C.yy));
            float2 x0  = v - vi + dot(vi, C.xx);
            float2 i1  = (x0.x > x0.y) ? float2(1.0, 0.0) : float2(0.0, 1.0);
            float4 x12 = x0.xyxy + C.xxzz;
            x12.xy -= i1;
            vi = SnoiseMod289_2(vi);
            float3 p  = SnoisePermute(SnoisePermute(vi.y + float3(0.0, i1.y, 1.0)) + vi.x + float3(0.0, i1.x, 1.0));
            float3 m  = max(0.5 - float3(dot(x0, x0), dot(x12.xy, x12.xy), dot(x12.zw, x12.zw)), 0.0);
            m = m * m; m = m * m;
            float3 x  = 2.0 * frac(p * C.www) - 1.0;
            float3 h  = abs(x) - 0.5;
            float3 ox = floor(x + 0.5);
            float3 a0 = x - ox;
            m *= 1.79284291400159 - 0.85373472095314 * (a0 * a0 + h * h);
            float3 g;
            g.x  = a0.x  * x0.x  + h.x  * x0.y;
            g.yz = a0.yz * x12.xz + h.yz * x12.yw;
            return 130.0 * dot(m, g);
        }

        // Bayer 8x8 抖动
        float Dither8x8Bayer(int x, int y)
        {
            const float dither[64] = {
                 1, 49, 13, 61,  4, 52, 16, 64,
                33, 17, 45, 29, 36, 20, 48, 32,
                 9, 57,  5, 53, 12, 60,  8, 56,
                41, 25, 37, 21, 44, 28, 40, 24,
                 3, 51, 15, 63,  2, 50, 14, 62,
                35, 19, 47, 31, 34, 18, 46, 30,
                11, 59,  7, 55, 10, 58,  6, 54,
                43, 27, 39, 23, 42, 26, 38, 22
            };
            return dither[y * 8 + x] / 64.0;
        }

        // 顶点风位移 (内联 BK_Wind, vertCtrl = v.color.g, 0=树干 1=叶尖)
        float3 CalcWindOffset(float3 posOS, float vertCtrl)
        {
            float3 posWS    = TransformObjectToWorld(posOS);
            float  t        = _Time.y;

            float2 burstUV  = posWS.xz + t * float2(WindBurstsSpeed, WindBurstsSpeed);
            float  burstN   = Snoise2D(burstUV * (WindBurstsScale / 100.0)) * 0.5 + 0.5;
            float  burstAmp = WindPower * burstN * WindBurstsPower;

            float  trunkRaw  = pow(saturate(1.0 - vertCtrl), _WindTrunkPosition);
            float  trunkAmp  = saturate(_WindTrunkContrast * (trunkRaw - 0.5) + 0.5);

            float  swing    = t * WindSpeed;
            float3 windDir  = float3(sin(swing) * burstAmp, 0.0, cos(swing) * burstAmp * 0.5);
            return windDir * trunkAmp * _WindMultiplier;
        }

        // 通用风+顶点变换 (返回世界坐标), 给 Forward/Shadow/DepthOnly 共用
        void ApplyWindToOS(inout float3 posOS, float vertCtrl)
        {
            posOS += CalcWindOffset(posOS, vertCtrl);
        }
        ENDHLSL

        // ─────────────── Pass 1: UniversalForward ───────────────
        Pass
        {
            Name "UniversalForward"
            Tags { "LightMode" = "UniversalForward" }

            Cull      [_CullMode]
            ZWrite    [_ZWrite]
            ZTest     [_ZTest]
            Blend     [_SrcMode] [_DstMode]
            ColorMask [_ColorMask]

            Stencil
            {
                Ref  [_StencilRef]
                Comp [_StencilComp]
                Pass [_StencilPass]
            }

            HLSLPROGRAM
            #pragma vertex   vert
            #pragma fragment frag
            #pragma target 3.0

            #pragma shader_feature_local _INVERTGRADIENT_ON
            #pragma shader_feature_local _HIDESIDES_ON

            #pragma multi_compile _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE _MAIN_LIGHT_SHADOWS_SCREEN
            #pragma multi_compile_fragment _ _SHADOWS_SOFT

            struct appdata
            {
                float4 positionOS : POSITION;
                float3 normalOS   : NORMAL;
                float4 tangentOS  : TANGENT;
                float4 color      : COLOR;
                float2 uv         : TEXCOORD0;
            };

            struct v2f
            {
                float4 positionCS : SV_POSITION;
                float2 uv         : TEXCOORD0;
                float3 positionWS : TEXCOORD1;
                half3  normalWS   : TEXCOORD2;
                half4  tangentWS  : TEXCOORD3;   // xyz: tangent, w: sign
                float4 screenPos  : TEXCOORD4;
                half3  vertexSH   : COLOR0;
            };

            v2f vert(appdata v)
            {
                v2f o;

                ApplyWindToOS(v.positionOS.xyz, v.color.g);

                float3 posWS    = TransformObjectToWorld(v.positionOS.xyz);
                float3 normalWS = TransformObjectToWorldNormal(v.normalOS);
                float  sgn      = v.tangentOS.w * GetOddNegativeScale();
                float3 tanWS    = TransformObjectToWorldDir(v.tangentOS.xyz);

                o.positionCS = TransformWorldToHClip(posWS);
                o.positionWS = posWS;
                o.normalWS   = normalWS;
                o.tangentWS  = half4(tanWS, sgn);
                o.uv         = v.uv;
                o.screenPos  = ComputeScreenPos(o.positionCS);

                OUTPUT_SH(normalWS, o.vertexSH);
                return o;
            }

            half4 frag(v2f i) : SV_Target
            {
                // —— UV 变换 ——
                float2 uvDiff   = i.uv * _Diffuse_ST.xy + _Diffuse_ST.zw;
                float2 uvNorm   = i.uv * _Normal_ST.xy  + _Normal_ST.zw;
                float2 uvMask   = i.uv * _Mask_ST.xy    + _Mask_ST.zw;

                // —— 采样 ——
                half4 diffuseTex = SAMPLE_TEXTURE2D(_Diffuse, sampler_Diffuse, uvDiff);
                half4 maskTex    = SAMPLE_TEXTURE2D(_Mask,    sampler_Mask,    uvMask);

                // —— 法线 ——
                half4 nMap   = SAMPLE_TEXTURE2D(_Normal, sampler_Normal, uvNorm);
                half3 nTS    = UnpackNormalScale(nMap, _NormalPower);
                half3 biTanWS = cross(i.normalWS, i.tangentWS.xyz) * i.tangentWS.w;
                half3x3 t2w   = half3x3(i.tangentWS.xyz, biTanWS, i.normalWS);
                half3 normalWS = normalize(TransformTangentToWorld(nTS, t2w));

                // —— 颜色梯度 (用几何法线 Y, 与原 ASE 一致) ——
                float gradN = i.normalWS.y;
                #ifdef _INVERTGRADIENT_ON
                    gradN = 1.0 - gradN;
                #endif
                // ASE Remap(_GradPos: 0..1 → -2..1) ≡ -2 + _GradPos * 3
                float gradRemap  = gradN + (-2.0 + _GradientPosition * 3.0);
                float gradFactor = saturate(gradRemap / max(_GradientFalloff, 1e-4));
                half3 gradColor  = lerp(_MainColor.rgb, _GradientColor.rgb, gradFactor);

                // —— 颜色变化 (世界 XZ noise + ColorDodge) ——
                float2 noiseUV   = i.positionWS.xz * (_NoiseScale / 100.0);
                half3  noiseSrc  = SAMPLE_TEXTURE2D(_ColorVariationNoise, sampler_ColorVariationNoise, noiseUV).rgb;
                half3  noisePow  = pow(noiseSrc, 3.0);
                half3  dodge     = saturate(_ColorVariation.rgb / max(1.0 - gradColor, 1e-5));
                half3  varied    = lerp(gradColor, dodge, saturate(_ColorVariationPower * noisePow));

                // —— Mask.b × _MainColor.a 控制变色范围 ——
                half3 albedo = lerp(diffuseTex.rgb, varied, _MainColor.a * maskTex.b);

                // —— 顶点遮蔽 ——
                half occlusion = pow(maskTex.g, _VertexOcclusionPower);

                // —— Opacity / HideSides Dither / Cutoff ——
                float opacity = diffuseTex.a;
                #ifdef _HIDESIDES_ON
                    float2 screenUV = i.screenPos.xy / i.screenPos.w * _ScreenParams.xy;
                    float  dither   = Dither8x8Bayer((int)fmod(screenUV.x, 8), (int)fmod(screenUV.y, 8));
                    float3 viewWS   = normalize(GetWorldSpaceViewDir(i.positionWS));
                    float3 faceN    = normalize(cross(ddy(i.positionWS), ddx(i.positionWS)));
                    float  facing   = abs(dot(viewWS, faceN));
                    float  edge     = saturate((1.0 - (1.0 - facing) * 2.0) * opacity * _HidePower);
                    opacity = step(dither, edge);
                #endif
                clip(opacity - _Cutoff);

                // —— 主光 + 阴影 ——
                float4 shadowCoord = TransformWorldToShadowCoord(i.positionWS);
                Light  mainLight   = GetMainLight(shadowCoord);
                float  shadowAtt   = mainLight.shadowAttenuation * mainLight.distanceAttenuation;
                float  NdotL       = saturate(dot(normalWS, mainLight.direction));
                half3  diffuseLit  = mainLight.color * NdotL * shadowAtt;

                // —— 环境光 (球谐) ——
                half3 ambient = i.vertexSH * albedo;

                // —— Translucency 叶片 SSS 近似 ——
                float3 viewDir   = normalize(GetWorldSpaceViewDir(i.positionWS));
                half3  lDirSSS   = mainLight.direction + normalWS * _TransNormalDistortion;
                float  transDot  = pow(saturate(dot(viewDir, -lDirSSS)), _TransScattering);
                half3  lightAtt  = lerp(mainLight.color, mainLight.color * shadowAtt, _TransShadow);
                half3  trans     = lightAtt * (transDot * _TransDirect + ambient * _TransAmbient) * _Translucency;

                // —— 合成 ——
                half3 col = albedo * diffuseLit * occlusion + ambient + albedo * trans;
                return half4(col, 1.0);
            }
            ENDHLSL
        }

        // ─────────────── Pass 2: ShadowCaster ───────────────
        Pass
        {
            Name "ShadowCaster"
            Tags { "LightMode" = "ShadowCaster" }

            ZWrite On
            ZTest  LEqual
            ColorMask 0
            Cull   [_CullMode]

            HLSLPROGRAM
            #pragma vertex   shadowVert
            #pragma fragment shadowFrag
            #pragma target 3.0

            #pragma multi_compile_vertex _ _CASTING_PUNCTUAL_LIGHT_SHADOW

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Shadows.hlsl"

            float3 _LightDirection;
            float3 _LightPosition;

            struct shadowAppdata
            {
                float4 positionOS : POSITION;
                float3 normalOS   : NORMAL;
                float4 color      : COLOR;
                float2 uv         : TEXCOORD0;
            };

            struct shadowV2F
            {
                float4 positionCS : SV_POSITION;
                float2 uv         : TEXCOORD0;
            };

            float4 GetShadowPositionHClip(float3 posWS, float3 normalWS)
            {
                #if _CASTING_PUNCTUAL_LIGHT_SHADOW
                    float3 lightDirectionWS = normalize(_LightPosition - posWS);
                #else
                    float3 lightDirectionWS = _LightDirection;
                #endif
                float4 positionCS = TransformWorldToHClip(ApplyShadowBias(posWS, normalWS, lightDirectionWS));
                #if UNITY_REVERSED_Z
                    positionCS.z = min(positionCS.z, UNITY_NEAR_CLIP_VALUE);
                #else
                    positionCS.z = max(positionCS.z, UNITY_NEAR_CLIP_VALUE);
                #endif
                return positionCS;
            }

            shadowV2F shadowVert(shadowAppdata v)
            {
                shadowV2F o;
                ApplyWindToOS(v.positionOS.xyz, v.color.g);
                float3 posWS    = TransformObjectToWorld(v.positionOS.xyz);
                float3 normalWS = TransformObjectToWorldNormal(v.normalOS);
                o.positionCS = GetShadowPositionHClip(posWS, normalWS);
                o.uv = v.uv;
                return o;
            }

            half4 shadowFrag(shadowV2F i) : SV_Target
            {
                float2 uvDiff = i.uv * _Diffuse_ST.xy + _Diffuse_ST.zw;
                half a = SAMPLE_TEXTURE2D(_Diffuse, sampler_Diffuse, uvDiff).a;
                clip(a - _Cutoff);
                return 0;
            }
            ENDHLSL
        }

        // ─────────────── Pass 3: DepthOnly ───────────────
        Pass
        {
            Name "DepthOnly"
            Tags { "LightMode" = "DepthOnly" }

            ZWrite On
            ColorMask 0
            Cull [_CullMode]

            HLSLPROGRAM
            #pragma vertex   depthVert
            #pragma fragment depthFrag
            #pragma target 3.0

            struct depthAppdata
            {
                float4 positionOS : POSITION;
                float4 color      : COLOR;
                float2 uv         : TEXCOORD0;
            };

            struct depthV2F
            {
                float4 positionCS : SV_POSITION;
                float2 uv         : TEXCOORD0;
            };

            depthV2F depthVert(depthAppdata v)
            {
                depthV2F o;
                ApplyWindToOS(v.positionOS.xyz, v.color.g);
                o.positionCS = TransformObjectToHClip(v.positionOS.xyz);
                o.uv = v.uv;
                return o;
            }

            half4 depthFrag(depthV2F i) : SV_Target
            {
                float2 uvDiff = i.uv * _Diffuse_ST.xy + _Diffuse_ST.zw;
                half a = SAMPLE_TEXTURE2D(_Diffuse, sampler_Diffuse, uvDiff).a;
                clip(a - _Cutoff);
                return 0;
            }
            ENDHLSL
        }
    }

    FallBack "Hidden/Universal Render Pipeline/FallbackError"
    CustomEditor "BK_ImpostorGUI"
}
