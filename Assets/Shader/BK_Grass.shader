Shader "BK/Grass"
{
    Properties
    {
        // ── 主图 ──
        [Header(Main Maps)][Space(10)]
        _MainTex("Albedo (a=Alpha)", 2D) = "white" {}
        _Normal ("Normal",            2D) = "bump"  {}
        _Noise  ("Noise",             2D) = "white" {}

        // ── 颜色 ──
        [Space(10)][Header(Colors)][Space(10)]
        _Color01("Color 01", Color) = (1,1,1,1)
        _Color02("Color 02", Color) = (1,1,1,1)

        // ── 表面参数 (Vec4) ──
        // _SurfaceParam: x=NormalPower y=NoiseTiling z=ColorVariationPower w=Smoothness
        [Space(10)][Header(Surface)][Space(10)]
        _SurfaceParam("Surface (NormPow, NoiseTile, ColorVarPow, Smooth)", Vector) = (1, 1.09, 1, 0.1)

        // ── 风 / 距离衰减 / Cutoff (Vec4) ──
        // _WindFadeParam: x=WindMultiplier y=DepthFadeMultiplier z=Cutoff w=未用
        [Space(10)][Header(Wind and Fade)][Space(10)]
        _WindFadeParam("Wind (Mult, DepthFadeMult, Cutoff, _)", Vector) = (1, 1, 0.29, 0)

        // ── UV 模式 keyword ──
        [Space(10)][Header(UV Mode)][Space(10)]
        [Toggle(_NORMALWORLDSPACEUVS_ON)] _NormalWorldSpaceUVs("Normal 使用世界 UV", Float) = 0
        [Toggle(_NOISEWORLDSPACEUVS_ON)]  _NoiseWorldSpaceUVs ("Noise 使用世界 UV",  Float) = 0

        // ── 渲染状态 (GUI 基础设置组使用) ──
        [Enum(UnityEngine.Rendering.CullMode)] _CullMode("剔除模式", Float) = 0  // Off (双面)
        [Enum(Opaque,0,Transparent,1,AlphaTest,2,Custom,3)] _BlendMode("混合模式", Float) = 2
        [Toggle] _ZWrite("深度写入", Float) = 1
        [Enum(UnityEngine.Rendering.CompareFunction)] _ZTest("深度测试", Float) = 4
        [Enum(UnityEngine.Rendering.BlendMode)] _SrcMode("源混合", Float) = 1   // One
        [Enum(UnityEngine.Rendering.BlendMode)] _DstMode("目标混合", Float) = 0  // Zero

        [Enum(UnityEngine.Rendering.ColorWriteMask)] _ColorMask("ColorMask", Float) = 15
        [Enum(UnityEngine.Rendering.CompareFunction)] _StencilComp("StencilComp", Float) = 8 // Always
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
            "Queue"           = "AlphaTest"
            "IgnoreProjector" = "True"
        }
        LOD 100
        AlphaToMask On

        HLSLINCLUDE
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"

        // —— Vector4 打包 + #define 还原语义 ——
        CBUFFER_START(UnityPerMaterial)
            float4 _MainTex_ST;
            half4  _Color01;
            half4  _Color02;

            float4 _SurfaceParam;
            #define _NormalPower            _SurfaceParam.x   // 法线强度 0..1
            #define _NoiseTiling            _SurfaceParam.y   // 世界 XZ -> UV 缩放
            #define _ColorVariationPower    _SurfaceParam.z   // 颜色变化强度 0..1
            #define _Smoothness             _SurfaceParam.w   // 平滑度 0..1

            float4 _WindFadeParam;
            #define _WindMultiplier         _WindFadeParam.x   // 风强度倍数
            #define _DepthFadeMultiplier    _WindFadeParam.y   // 距离衰减系数
            #define _Cutoff                 _WindFadeParam.z   // AlphaTest 阈值
            // w = 未用
        CBUFFER_END

        // —— 全局参数 (由场景脚本 Shader.SetGlobalFloat 注入, 不属于材质 cbuffer) ——
        float MicroSpeed;       // 微风时间倍速
        float MicroFrequency;   // 微风空间频率
        float MicroPower;       // 微风幅度基准
        float GrassRenderDist;  // 草显示距离 (远端开始 fade)

        TEXTURE2D(_MainTex); SAMPLER(sampler_MainTex);
        TEXTURE2D(_Normal);  SAMPLER(sampler_Normal);
        TEXTURE2D(_Noise);   SAMPLER(sampler_Noise);

        // ───────────── 工具函数 ─────────────

        // Simplex Noise 2D (内联自 ASE BK_Wind)
        float3 GrassSnoiseMod289_3(float3 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
        float2 GrassSnoiseMod289_2(float2 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
        float3 GrassSnoisePermute(float3 x)  { return GrassSnoiseMod289_3(((x * 34.0) + 1.0) * x); }
        float GrassSnoise2D(float2 v)
        {
            const float4 C = float4(0.211324865405187, 0.366025403784439, -0.577350269189626, 0.024390243902439);
            float2 vi  = floor(v + dot(v, C.yy));
            float2 x0  = v - vi + dot(vi, C.xx);
            float2 i1  = (x0.x > x0.y) ? float2(1.0, 0.0) : float2(0.0, 1.0);
            float4 x12 = x0.xyxy + C.xxzz;
            x12.xy -= i1;
            vi = GrassSnoiseMod289_2(vi);
            float3 p  = GrassSnoisePermute(GrassSnoisePermute(vi.y + float3(0.0, i1.y, 1.0)) + vi.x + float3(0.0, i1.x, 1.0));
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

        // 草微风顶点位移
        //   原 ASE 公式 (含等价化简):
        //     phasePos = (worldPos.zyx)
        //     panner    = phasePos.xy + _Time.y * (MicroSpeed * 0.5)
        //     n         = snoise(panner) * 0.5 + 0.5     // [0,1]
        //     raw3      = sin( (phasePos + n) * (MicroFrequency * 2.0) ) * uvY * MicroPower * vertColR
        //     offset.xyz= raw3 * (12, 3.6, 1) * 0.05 * _WindMultiplier
        //                 = raw3 * (0.6, 0.18, 0.05) * _WindMultiplier
        float3 CalcMicroWindOffset(float3 posOS, float uvY, float vertColR)
        {
            float3 posWS    = TransformObjectToWorld(posOS);
            float3 phasePos = float3(posWS.z, posWS.y, posWS.x);

            float2 panner = phasePos.xy + _Time.y * (MicroSpeed * 0.5);
            float  n      = GrassSnoise2D(panner) * 0.5 + 0.5;

            float3 raw = sin((phasePos + n) * (MicroFrequency * 2.0)) * uvY * MicroPower * vertColR;
            return raw * float3(0.6, 0.18, 0.05) * _WindMultiplier;
        }

        void ApplyMicroWindToOS(inout float3 posOS, float uvY, float vertColR)
        {
            posOS += CalcMicroWindOffset(posOS, uvY, vertColR);
        }

        // 草距离衰减 (返回 1=近, 0=远)
        // 等价 ASE 的:
        //   total = max(GrassRenderDist * _DepthFadeMultiplier, 100)
        //   offset = (GrassRenderDist * _DepthFadeMultiplier) / 2
        //   cameraDepthFade = (viewZ - _ProjectionParams.y - offset) / total
        //   DistanceFade    = 1 - cameraDepthFade
        float CalcGrassDistanceFade(float viewZ)
        {
            float gd     = GrassRenderDist * _DepthFadeMultiplier;
            float total  = max(gd, 100.0);
            float offset = gd * 0.5;
            float fadeIn = (viewZ - _ProjectionParams.y - offset) / total;
            return 1.0 - fadeIn;
        }

        // Built-in CG `GammaToLinearSpace` 的 fast 多项式近似 (与 Unity Standard CG 一致)
        float GrassGammaToLinearApprox(float c)
        {
            return c * (c * (c * 0.305306011 + 0.682171111) + 0.012522878);
        }

        // 草根 / 草尖透明度过渡 (实际为草根淡入到 1, 草尖一直为 1)
        //   remap uv.y [0.11, 0.52] -> [1.5, 8] => 在 uv.y < 0.0846 时 remap < 0, 进而 base ≈ 0
        //   gammaToLinear 让 0~1 段曲线偏向 0, 形成柔和的草根边缘
        float CalcGrassBaseOpacity(float uvY)
        {
            float remap = 1.5 + (uvY - 0.11) * (8.0 - 1.5) / (0.52 - 0.11);
            float linV  = GrassGammaToLinearApprox(remap);
            return saturate(linV);
        }

        // 与原 ASE 同款 RGBToHSV (返回 (h, s, v))
        float3 GrassRGBToHSV(float3 c)
        {
            float4 K = float4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
            float4 p = lerp(float4(c.bg, K.wz), float4(c.gb, K.xy), step(c.b, c.g));
            float4 q = lerp(float4(p.xyw, c.r), float4(c.r, p.yzx), step(p.x, c.r));
            float  d = q.x - min(q.w, q.y);
            const float e = 1.0e-10;
            return float3(abs(q.z + (q.w - q.y) / (6.0 * d + e)), d / (q.x + e), q.x);
        }

        // 计算 Normal / Noise 的最终 UV (worldUV 与 meshUV 两种)
        float2 GrassWorldSpaceUV(float3 posWS)
        {
            return float2(posWS.x, posWS.z) * _NoiseTiling;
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

            #pragma shader_feature_local _NORMALWORLDSPACEUVS_ON
            #pragma shader_feature_local _NOISEWORLDSPACEUVS_ON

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
                float4 vertexColor: COLOR0;
                float  viewZ      : TEXCOORD4;
                half3  vertexSH   : TEXCOORD5;
            };

            v2f vert(appdata v)
            {
                v2f o;

                // 顶点风: vertCtrl = color.r, uvY 用 mesh uv
                ApplyMicroWindToOS(v.positionOS.xyz, v.uv.y, v.color.r);

                float3 posWS    = TransformObjectToWorld(v.positionOS.xyz);
                float3 normalWS = TransformObjectToWorldNormal(v.normalOS);
                float  sgn      = v.tangentOS.w * GetOddNegativeScale();
                float3 tanWS    = TransformObjectToWorldDir(v.tangentOS.xyz);

                o.positionCS  = TransformWorldToHClip(posWS);
                o.positionWS  = posWS;
                o.normalWS    = normalWS;
                o.tangentWS   = half4(tanWS, sgn);
                o.uv          = v.uv;
                o.vertexColor = v.color;
                // ASE 中 customSurfaceDepth = -UnityObjectToViewPos(vertexPos).z
                // URP 等价: -mul(GetWorldToViewMatrix(), float4(posWS,1)).z
                o.viewZ       = -TransformWorldToView(posWS).z;

                OUTPUT_SH(normalWS, o.vertexSH);
                return o;
            }

            half4 frag(v2f i) : SV_Target
            {
                // —— UV 计算 ——
                float2 uvMain  = i.uv * _MainTex_ST.xy + _MainTex_ST.zw;
                float2 uvWorld = GrassWorldSpaceUV(i.positionWS);

                #ifdef _NORMALWORLDSPACEUVS_ON
                    float2 uvNormal = uvWorld;
                #else
                    float2 uvNormal = i.uv;
                #endif

                #ifdef _NOISEWORLDSPACEUVS_ON
                    float2 uvNoise = uvWorld;
                #else
                    float2 uvNoise = i.uv;
                #endif

                // —— 采样 ——
                half4 mainTex  = SAMPLE_TEXTURE2D(_MainTex, sampler_MainTex, uvMain);
                half4 normalTex= SAMPLE_TEXTURE2D(_Normal,  sampler_Normal,  uvNormal);
                half4 noiseTex = SAMPLE_TEXTURE2D(_Noise,   sampler_Noise,   uvNoise);

                // —— Albedo (两色 × 噪声 × 主图) ——
                half  lerpW   = noiseTex.r * _ColorVariationPower;
                half4 baseCol = lerp(_Color01, _Color02, lerpW);
                half4 albedo  = baseCol * mainTex;

                // —— 法线 (TS -> WS) ——
                half3 nTS     = UnpackNormalScale(normalTex, _NormalPower);
                half3 biTanWS = cross(i.normalWS, i.tangentWS.xyz) * i.tangentWS.w;
                half3x3 t2w   = half3x3(i.tangentWS.xyz, biTanWS, i.normalWS);
                half3 normalWS= normalize(TransformTangentToWorld(nTS, t2w));

                // —— Alpha (基础 alpha × 距离 fade × 草尖渐隐) ——
                float baseOpacity = CalcGrassBaseOpacity(i.uv.y);
                float distFade    = saturate(CalcGrassDistanceFade(i.viewZ));
                float alpha       = mainTex.a * distFade * baseOpacity;
                clip(alpha - _Cutoff);

                // —— Smoothness: _Smoothness * vertexColor.r * (1 - pow(value, 1.5)) ——
                float3 hsv      = GrassRGBToHSV(mainTex.rgb);
                float  brightInv= 1.0 - pow(hsv.z, 1.5);
                half   smooth   = _Smoothness * (i.vertexColor.r * brightInv);

                // —— PBR (UniversalFragmentPBR) ——
                SurfaceData surf = (SurfaceData)0;
                surf.albedo            = albedo.rgb;
                surf.metallic          = 0;
                surf.specular          = 0;
                surf.smoothness        = smooth;
                surf.normalTS          = nTS;
                surf.emission          = 0;
                surf.occlusion         = 1;
                surf.alpha             = 1;
                surf.clearCoatMask     = 0;
                surf.clearCoatSmoothness= 0;

                InputData inp = (InputData)0;
                inp.positionWS              = i.positionWS;
                inp.normalWS                = normalWS;
                inp.viewDirectionWS         = SafeNormalize(GetWorldSpaceViewDir(i.positionWS));
                inp.shadowCoord             = TransformWorldToShadowCoord(i.positionWS);
                inp.fogCoord                = 0;
                inp.vertexLighting          = 0;
                inp.bakedGI                 = SampleSHPixel(i.vertexSH, normalWS);
                inp.normalizedScreenSpaceUV = 0;
                inp.shadowMask              = half4(1,1,1,1);

                half4 col = UniversalFragmentPBR(inp, surf);
                return half4(col.rgb, 1.0);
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
            AlphaToMask Off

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
                float  viewZ      : TEXCOORD1;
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
                ApplyMicroWindToOS(v.positionOS.xyz, v.uv.y, v.color.r);
                float3 posWS    = TransformObjectToWorld(v.positionOS.xyz);
                float3 normalWS = TransformObjectToWorldNormal(v.normalOS);
                o.positionCS = GetShadowPositionHClip(posWS, normalWS);
                o.uv         = v.uv;
                o.viewZ      = -TransformWorldToView(posWS).z;
                return o;
            }

            half4 shadowFrag(shadowV2F i) : SV_Target
            {
                float2 uvMain = i.uv * _MainTex_ST.xy + _MainTex_ST.zw;
                half a = SAMPLE_TEXTURE2D(_MainTex, sampler_MainTex, uvMain).a;
                float baseOp = CalcGrassBaseOpacity(i.uv.y);
                float fade   = saturate(CalcGrassDistanceFade(i.viewZ));
                clip(a * fade * baseOp - _Cutoff);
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
            AlphaToMask Off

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
                float  viewZ      : TEXCOORD1;
            };

            depthV2F depthVert(depthAppdata v)
            {
                depthV2F o;
                ApplyMicroWindToOS(v.positionOS.xyz, v.uv.y, v.color.r);
                float3 posWS = TransformObjectToWorld(v.positionOS.xyz);
                o.positionCS = TransformObjectToHClip(v.positionOS.xyz);
                o.uv         = v.uv;
                o.viewZ      = -TransformWorldToView(posWS).z;
                return o;
            }

            half4 depthFrag(depthV2F i) : SV_Target
            {
                float2 uvMain = i.uv * _MainTex_ST.xy + _MainTex_ST.zw;
                half a = SAMPLE_TEXTURE2D(_MainTex, sampler_MainTex, uvMain).a;
                float baseOp = CalcGrassBaseOpacity(i.uv.y);
                float fade   = saturate(CalcGrassDistanceFade(i.viewZ));
                clip(a * fade * baseOp - _Cutoff);
                return 0;
            }
            ENDHLSL
        }
    }

    FallBack "Hidden/Universal Render Pipeline/FallbackError"
    CustomEditor "BK_GrassGUI"
}
