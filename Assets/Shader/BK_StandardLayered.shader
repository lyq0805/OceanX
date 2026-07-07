Shader "BK/StandardLayered"
{
    Properties
    {
        // ── Mesh Maps (Base 层, 标准 UV) ──
        [Header(Mesh Maps)][Space(10)]
        _Color("主色", Color) = (1,1,1,1)
        _MainTex("Albedo", 2D) = "white" {}
        _BumpMap("Normal", 2D) = "bump" {}
        _MetallicGlossMap("Metallic(R) Occlusion(G) Smoothness(A)", 2D) = "black" {}
        // _BaseMROSParam: x=NormalPower y=MetallicPower z=SmoothnessPower w=OcclusionPower
        _BaseMROSParam("Base MROS (NPow, MPow, SPow, OPow)", Vector) = (1, 0, 1, 1)

        // ── Layer 控制 (混合参数) ──
        [Space(10)][Header(Layer)][Space(10)]
        [Toggle(_USEVERTEXCOLOR_ON)] _UseVertexColor("使用顶点色 (否则用 Detail 法线 Y)", Float) = 0
        [KeywordEnum(R,G,B,A)] _VertexColorChannel("顶点色通道", Float) = 2
        // _LayerCtrlParam: x=Power y=Threshold z=Position w=Contrast
        _LayerCtrlParam("Layer (Power, Threshold, Position, Contrast)", Vector) = (0.5, 50, 0, 0)

        // ── Layer Maps (Detail 层, UV 采样 × _Tiling) ──
        [Space(10)][Header(Layer Maps)][Space(10)]
        _2ndColor("Detail 主色 (a=BlendAlpha 强度)", Color) = (1,1,1,1)
        _DetailAlbedo("Detail Albedo", 2D) = "white" {}
        _DetailNormalMap("Detail Normal", 2D) = "bump" {}
        _DetailMetallicGlossMap("Detail Metallic(R) Occlusion(G) Smoothness(A)", 2D) = "black" {}
        // _DetailParam: x=Tiling y=BlendPower z=DetailNormalPower w=未用
        _DetailParam("Detail (Tiling, BlendPower, DetailNPow, _)", Vector) = (1, 0.2, 1, 0)

        // ── 渲染状态 (GUI 基础设置组使用) ──
        [Enum(UnityEngine.Rendering.CullMode)] _CullMode("剔除模式", Float) = 2
        [Enum(Opaque,0,Transparent,1,AlphaTest,2,Custom,3)] _BlendMode("混合模式", Float) = 0
        [Toggle] _ZWrite("深度写入", Float) = 1
        [Enum(UnityEngine.Rendering.CompareFunction)] _ZTest("深度测试", Float) = 4
        [Enum(UnityEngine.Rendering.BlendMode)] _SrcMode("源混合", Float) = 1
        [Enum(UnityEngine.Rendering.BlendMode)] _DstMode("目标混合", Float) = 0

        [Enum(UnityEngine.Rendering.ColorWriteMask)] _ColorMask("ColorMask", Float) = 15
        [Enum(UnityEngine.Rendering.CompareFunction)] _StencilComp("StencilComp", Float) = 8
        [Enum(UnityEngine.Rendering.StencilOp)] _StencilPass("StencilPass", Float) = 0
        _StencilRef("StencilRef", Int) = 0
        [Toggle] _ShowAdvanced("显示高级设置", Float) = 0
    }

    SubShader
    {
        Tags
        {
            "RenderType"     = "Opaque"
            "RenderPipeline" = "UniversalPipeline"
            "Queue"          = "Geometry"
        }
        LOD 200

        HLSLINCLUDE
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
        #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"

        // —— Vector4 打包 + #define 还原语义 ——
        CBUFFER_START(UnityPerMaterial)
            float4 _MainTex_ST;
            float4 _BumpMap_ST;
            float4 _MetallicGlossMap_ST;
            float4 _DetailAlbedo_ST;
            float4 _DetailNormalMap_ST;
            float4 _DetailMetallicGlossMap_ST;

            half4 _Color;
            half4 _2ndColor;

            float4 _BaseMROSParam;
            #define _NormalPower      _BaseMROSParam.x   // Base 法线强度 0..1
            #define _MetallicPower    _BaseMROSParam.y   // 加性 metallic 偏移
            #define _SmoothnessPower  _BaseMROSParam.z   // smoothness 乘数
            #define _OcclusionPower   _BaseMROSParam.w   // occlusion pow 指数

            float4 _LayerCtrlParam;
            #define _LayerPower       _LayerCtrlParam.x   // 混合强度偏移 0..1
            #define _LayerThreshold   _LayerCtrlParam.y   // 0..50, 控制 pow 锐度
            #define _LayerPosition    _LayerCtrlParam.z   // 输入 pow 指数 (定中点)
            #define _LayerContrast    _LayerCtrlParam.w   // 对比度

            float4 _DetailParam;
            #define _Tiling           _DetailParam.x      // Detail UV 缩放
            #define _BlendPower       _DetailParam.y      // Detail 法线注入强度 0..1
            #define _DetailNormalPower _DetailParam.z     // Detail 法线 unpack scale
            // w = 未用
        CBUFFER_END

        TEXTURE2D(_MainTex);                SAMPLER(sampler_MainTex);
        TEXTURE2D(_BumpMap);                SAMPLER(sampler_BumpMap);
        TEXTURE2D(_MetallicGlossMap);       SAMPLER(sampler_MetallicGlossMap);
        TEXTURE2D(_DetailAlbedo);           SAMPLER(sampler_DetailAlbedo);
        TEXTURE2D(_DetailNormalMap);        SAMPLER(sampler_DetailNormalMap);
        TEXTURE2D(_DetailMetallicGlossMap); SAMPLER(sampler_DetailMetallicGlossMap);

        // —— ASE CalculateContrast 对标量等价: c*(v-0.5)+0.5 ——
        float ApplyContrast(float c, float v)
        {
            return c * (v - 0.5) + 0.5;
        }

        // —— 按 KeywordEnum 选顶点色通道 ——
        float SelectVertexColorChannel(float4 vc)
        {
            #if defined(_VERTEXCOLORCHANNEL_R)
                return vc.r;
            #elif defined(_VERTEXCOLORCHANNEL_G)
                return vc.g;
            #elif defined(_VERTEXCOLORCHANNEL_A)
                return vc.a;
            #else // 默认 B
                return vc.b;
            #endif
        }

        // —— 计算 BlendAlpha (Base ↔ Detail 混合权重), 复刻 ASE 公式 ——
        // vcChannel: 顶点色选道值; detailNormalWS_Y: Detail 法线投到世界后的 Y 分量
        float CalcBlendAlpha(float vcChannel, float detailNormalWS_Y)
        {
            float input;
            #if defined(_USEVERTEXCOLOR_ON)
                // VertexColor 模式: 经过 pow(Position) + Contrast + clamp 处理
                float t = pow(abs(vcChannel), _LayerPosition);
                t = saturate(ApplyContrast(_LayerContrast, t));
                // ASE: pow(t, 1-_LayerPower) * t = t^(2-_LayerPower)
                input = t * pow(t, 1.0 - _LayerPower);
            #else
                // 世界法线 Y 模式: 直接用 Detail 法线投到世界后的 Y, 不经 pow/Contrast
                input = detailNormalWS_Y;
            #endif

            float added = saturate(input + _LayerPower);
            // Remap _LayerThreshold(0..50) 到 (0.001..49.951) 作 pow 指数
            float expVal = 0.001 + 0.999 * _LayerThreshold;
            return _2ndColor.a * pow(saturate(added), expVal);
        }

        // —— Layered 法线中间结果 (Forward 与 DepthNormals 共用) ——
        struct LayeredNormalData
        {
            half3 baseNormalTS;
            half3 detailNormalTS;
            half3 finalNormalTS;
            half3 finalNormalWS;
            float blendAlpha;
        };

        // —— 采样 Base + Detail Normal Map, 复刻 ASE 混合公式, 输出统一的 blended 法线 ——
        // basicMix    : 按 BlendAlpha 直接 lerp
        // hybridMix   : Detail 法线被 BlendAlpha 衰减后, 与 Base BlendNormal 叠加 (效果更"凸")
        // final       : lerp(basicMix, hybridMix, _BlendPower)
        LayeredNormalData ComputeLayeredNormal(
            float2 uvBase, float2 uvDetail,
            half3 normalWS, half3 tangentWS, float tangentSign,
            float4 vertexColor)
        {
            LayeredNormalData d;

            half4 baseNormalTex = SAMPLE_TEXTURE2D(_BumpMap,         sampler_BumpMap,         uvBase);
            half4 dNormalTex    = SAMPLE_TEXTURE2D(_DetailNormalMap, sampler_DetailNormalMap, uvDetail);

            d.baseNormalTS   = UnpackNormalScale(baseNormalTex, _NormalPower);
            d.detailNormalTS = UnpackNormalScale(dNormalTex,   _DetailNormalPower);

            half3 bitangentWS = cross(normalWS, tangentWS) * tangentSign;
            half3x3 tangentToWorld = half3x3(tangentWS, bitangentWS, normalWS);

            half3 detailNormalWS = normalize(TransformTangentToWorld(d.detailNormalTS, tangentToWorld));

            float vcChan = SelectVertexColorChannel(vertexColor);
            d.blendAlpha = CalcBlendAlpha(vcChan, detailNormalWS.y);

            half3 basicMix     = lerp(d.baseNormalTS, d.detailNormalTS, d.blendAlpha);
            half3 detailDamped = lerp(half3(0, 0, 1), d.detailNormalTS, d.blendAlpha);
            half3 hybridMix    = BlendNormal(d.baseNormalTS, detailDamped);
            d.finalNormalTS    = lerp(basicMix, hybridMix, _BlendPower);
            d.finalNormalWS    = normalize(TransformTangentToWorld(d.finalNormalTS, tangentToWorld));

            return d;
        }

        // —— 采样三套贴图并组合, 输出 SurfaceData/InputData 供 PBR 光照使用 ——
        // 注: bakedGI 由 frag 在调用本函数后单独填充 (因 lightmapUV / vertexSH 由宏互斥声明)
        void BuildSurfaceAndInput(
            float2 uvBase, float2 uvDetail, float3 positionWS,
            half3 normalWS, half3 tangentWS, float tangentSign,
            float4 vertexColor, float4 screenPosNDC,
            out SurfaceData surf, out InputData inp)
        {
            // —— Base Albedo/MROS 采样 (Normal 由 ComputeLayeredNormal 采样) ——
            half4 baseAlbedoTex = SAMPLE_TEXTURE2D(_MainTex,          sampler_MainTex,          uvBase);
            half4 baseMROSTex   = SAMPLE_TEXTURE2D(_MetallicGlossMap, sampler_MetallicGlossMap, uvBase);
            half3 baseAlbedo    = baseAlbedoTex.rgb * _Color.rgb;
            // baseMROSTex: R=Metallic, G=Occlusion, A=Smoothness

            // —— Detail Albedo/MROS 采样 (UV × _Tiling) ——
            half4 dAlbedoTex    = SAMPLE_TEXTURE2D(_DetailAlbedo,           sampler_DetailAlbedo,           uvDetail);
            half4 dMROSTex      = SAMPLE_TEXTURE2D(_DetailMetallicGlossMap, sampler_DetailMetallicGlossMap, uvDetail);
            half3 detailAlbedo  = dAlbedoTex.rgb * _2ndColor.rgb;

            // —— 法线混合 + BlendAlpha (共享 helper) ——
            LayeredNormalData nd = ComputeLayeredNormal(
                uvBase, uvDetail, normalWS, tangentWS, tangentSign, vertexColor);

            // —— Albedo 混合 ——
            half3 albedo = lerp(baseAlbedo, detailAlbedo, nd.blendAlpha);

            // —— MROS 混合 ——
            half metallic   = lerp(baseMROSTex.r, dMROSTex.r, nd.blendAlpha) + _MetallicPower;
            half smoothness = lerp(baseMROSTex.a, dMROSTex.a, nd.blendAlpha) * _SmoothnessPower;
            half occlusion  = pow(saturate(lerp(baseMROSTex.g, dMROSTex.g, nd.blendAlpha)), _OcclusionPower);

            // —— 填 SurfaceData ——
            surf.albedo               = saturate(albedo);
            surf.specular             = 0;
            surf.metallic             = saturate(metallic);
            surf.smoothness           = saturate(smoothness);
            surf.normalTS             = nd.finalNormalTS;
            surf.emission             = 0;
            surf.occlusion            = saturate(occlusion);
            surf.alpha                = 1;
            surf.clearCoatMask        = 0;
            surf.clearCoatSmoothness  = 0;

            // —— 填 InputData (bakedGI 留给 frag 单独填充) ——
            inp = (InputData)0;
            inp.positionWS                = positionWS;
            inp.normalWS                  = nd.finalNormalWS;
            inp.viewDirectionWS           = SafeNormalize(GetWorldSpaceViewDir(positionWS));
            inp.shadowCoord               = TransformWorldToShadowCoord(positionWS);
            inp.fogCoord                  = 0;
            inp.vertexLighting            = 0;
            inp.bakedGI                   = 0;
            inp.normalizedScreenSpaceUV   = screenPosNDC.xy / screenPosNDC.w;
            inp.shadowMask                = half4(1, 1, 1, 1);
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
            #pragma target 3.5

            #pragma shader_feature_local _USEVERTEXCOLOR_ON
            #pragma shader_feature_local _VERTEXCOLORCHANNEL_R _VERTEXCOLORCHANNEL_G _VERTEXCOLORCHANNEL_B _VERTEXCOLORCHANNEL_A

            #pragma multi_compile _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE _MAIN_LIGHT_SHADOWS_SCREEN
            #pragma multi_compile _ _ADDITIONAL_LIGHTS_VERTEX _ADDITIONAL_LIGHTS
            #pragma multi_compile_fragment _ _ADDITIONAL_LIGHT_SHADOWS
            #pragma multi_compile_fragment _ _SHADOWS_SOFT
            #pragma multi_compile_fragment _ _REFLECTION_PROBE_BLENDING
            #pragma multi_compile_fragment _ _REFLECTION_PROBE_BOX_PROJECTION
            #pragma multi_compile _ LIGHTMAP_ON
            #pragma multi_compile _ DIRLIGHTMAP_COMBINED

            struct appdata
            {
                float4 positionOS : POSITION;
                float3 normalOS   : NORMAL;
                float4 tangentOS  : TANGENT;
                float4 color      : COLOR;
                float2 uv         : TEXCOORD0;
                float2 lightmapUV : TEXCOORD1;
            };

            struct v2f
            {
                float4 positionCS : SV_POSITION;
                float2 uvBase     : TEXCOORD0;
                float2 uvDetail   : TEXCOORD1;
                float3 positionWS : TEXCOORD2;
                half3  normalWS   : TEXCOORD3;
                half4  tangentWS  : TEXCOORD4;  // xyz: tangent, w: sign
                float4 vertexColor: COLOR0;
                float4 screenPos  : TEXCOORD5;
                // 宏会根据 LIGHTMAP_ON 互斥声明 lightmapUV (float2) 或 vertexSH (half3) 占 TEXCOORD6
                DECLARE_LIGHTMAP_OR_SH(lightmapUV, vertexSH, 6);
            };

            v2f vert(appdata v)
            {
                v2f o;

                float3 posWS    = TransformObjectToWorld(v.positionOS.xyz);
                float3 normalWS = TransformObjectToWorldNormal(v.normalOS);
                float  sgn      = v.tangentOS.w * GetOddNegativeScale();
                float3 tanWS    = TransformObjectToWorldDir(v.tangentOS.xyz);

                o.positionCS = TransformWorldToHClip(posWS);
                o.positionWS = posWS;
                o.normalWS   = normalWS;
                o.tangentWS  = half4(tanWS, sgn);
                o.uvBase     = v.uv * _MainTex_ST.xy + _MainTex_ST.zw;
                o.uvDetail   = v.uv * _Tiling;
                o.vertexColor= v.color;
                o.screenPos  = ComputeScreenPos(o.positionCS);

                OUTPUT_LIGHTMAP_UV(v.lightmapUV, unity_LightmapST, o.lightmapUV);
                OUTPUT_SH(normalWS, o.vertexSH);
                return o;
            }

            half4 frag(v2f i) : SV_Target
            {
                SurfaceData surf;
                InputData inp;
                BuildSurfaceAndInput(
                    i.uvBase, i.uvDetail, i.positionWS,
                    i.normalWS, i.tangentWS.xyz, i.tangentWS.w,
                    i.vertexColor, i.screenPos,
                    surf, inp);

                // SAMPLE_GI 宏自动选用 lightmapUV (LIGHTMAP_ON) 或 vertexSH (否则), 两者只有一个真实存在
                inp.bakedGI = SAMPLE_GI(i.lightmapUV, i.vertexSH, inp.normalWS);

                return UniversalFragmentPBR(inp, surf);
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
            #pragma target 3.5

            #pragma multi_compile_vertex _ _CASTING_PUNCTUAL_LIGHT_SHADOW

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Shadows.hlsl"

            float3 _LightDirection;
            float3 _LightPosition;

            struct shadowAppdata
            {
                float4 positionOS : POSITION;
                float3 normalOS   : NORMAL;
                float2 uv         : TEXCOORD0;
            };

            struct shadowV2F
            {
                float4 positionCS : SV_POSITION;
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
                float3 posWS    = TransformObjectToWorld(v.positionOS.xyz);
                float3 normalWS = TransformObjectToWorldNormal(v.normalOS);
                o.positionCS = GetShadowPositionHClip(posWS, normalWS);
                return o;
            }

            half4 shadowFrag(shadowV2F i) : SV_Target
            {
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
            #pragma target 3.5

            struct depthAppdata
            {
                float4 positionOS : POSITION;
            };

            struct depthV2F
            {
                float4 positionCS : SV_POSITION;
            };

            depthV2F depthVert(depthAppdata v)
            {
                depthV2F o;
                o.positionCS = TransformObjectToHClip(v.positionOS.xyz);
                return o;
            }

            half4 depthFrag(depthV2F i) : SV_Target
            {
                return 0;
            }
            ENDHLSL
        }

        // ─────────────── Pass 4: DepthNormals ───────────────
        // 写入 _CameraNormalsTexture (供 SSAO / 屏幕空间描边 / Contact Shadows 消费)
        // 复用与 UniversalForward 一致的 Base+Detail 混合法线, 保证 SSAO 拾取到 Detail 细节
        Pass
        {
            Name "DepthNormals"
            Tags { "LightMode" = "DepthNormals" }

            ZWrite On
            Cull [_CullMode]

            HLSLPROGRAM
            #pragma vertex   depthNormalsVert
            #pragma fragment depthNormalsFrag
            #pragma target 3.5

            // BlendAlpha 依赖顶点色通路, 变体必须与 Forward Pass 保持一致
            #pragma shader_feature_local _USEVERTEXCOLOR_ON
            #pragma shader_feature_local _VERTEXCOLORCHANNEL_R _VERTEXCOLORCHANNEL_G _VERTEXCOLORCHANNEL_B _VERTEXCOLORCHANNEL_A

            struct depthNormalsAppdata
            {
                float4 positionOS : POSITION;
                float3 normalOS   : NORMAL;
                float4 tangentOS  : TANGENT;
                float4 color      : COLOR;
                float2 uv         : TEXCOORD0;
            };

            struct depthNormalsV2F
            {
                float4 positionCS : SV_POSITION;
                float2 uvBase     : TEXCOORD0;
                float2 uvDetail   : TEXCOORD1;
                half3  normalWS   : TEXCOORD2;
                half4  tangentWS  : TEXCOORD3;   // xyz: tangent, w: sign
                float4 vertexColor: COLOR0;
            };

            depthNormalsV2F depthNormalsVert(depthNormalsAppdata v)
            {
                depthNormalsV2F o;

                float3 posWS    = TransformObjectToWorld(v.positionOS.xyz);
                float3 normalWS = TransformObjectToWorldNormal(v.normalOS);
                float  sgn      = v.tangentOS.w * GetOddNegativeScale();
                float3 tanWS    = TransformObjectToWorldDir(v.tangentOS.xyz);

                o.positionCS  = TransformWorldToHClip(posWS);
                o.normalWS    = normalWS;
                o.tangentWS   = half4(tanWS, sgn);
                o.uvBase      = v.uv * _MainTex_ST.xy + _MainTex_ST.zw;
                o.uvDetail    = v.uv * _Tiling;
                o.vertexColor = v.color;
                return o;
            }

            half4 depthNormalsFrag(depthNormalsV2F i) : SV_Target
            {
                LayeredNormalData nd = ComputeLayeredNormal(
                    i.uvBase, i.uvDetail,
                    i.normalWS, i.tangentWS.xyz, i.tangentWS.w,
                    i.vertexColor);

                // URP _CameraNormalsTexture 存世界空间法线, alpha=0
                return half4(NormalizeNormalPerPixel(nd.finalNormalWS), 0.0);
            }
            ENDHLSL
        }
    }

    FallBack "Hidden/Universal Render Pipeline/FallbackError"
    CustomEditor "BK_StandardLayeredGUI"
}
