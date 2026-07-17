Shader "Water/Ocean_Array"
{
    Properties
    {
    	[Space()]
    	_PosUVScale("世界UV缩放",float) = 200.0
    	[Space()]
	    [NoScaleOffset] _DispTexArray("置换贴图Array",2DArray) = "black" {}
        _DispPow("置换强度",float) = 1.0
    	
        [Space()]
    	[NoScaleOffset] _NormalTexArray("法线贴图Array",2DArray) = "bump" {}
    	_NormalScale("法线强度",float) = 0.5
    	
    	[Space(15)]
    	_ShallowColor("浅水颜色",Color) = (1,1,1,1)
        _DeepColor("深水颜色",Color) = (1,1,1,1)
        _DepthScale("深度缩放",float) = 20.0
        _ShallowThreshold("浅水阈值",range(0.0,1.0)) = 0.5
        _DeepThreshold("深水阈值",range(0.1,1.0)) = 0.5
        _FresnelPower("菲涅尔指数",float) = 1.0
        _VisibilityDensity("能见度密度",range(0.01,1.0)) = 0.1
        
        [Space(15)]
        _BumpMap("BumpMap", 2D) = "bump" {}
        _BumpScale("Scale", Float) = 1.0
        _BumpAnimSpeed("BumpAnimSpeed [XY]",vector) = (0,0,0,0)
        _NormalDistort("法线扰动",range(0,1)) = 0.5
        
        [Space(15)]
        [Toggle(SSR_ON)] _EnableSSR("启用屏幕空间反射",float) = 0
        _ReflectionMap("反射贴图 A通道为反射光强",2D) = "black" {}
        _ReflectionPow("反射强度",float) = 1.0
        
        [Space(15)]
        [Toggle(BRDF_SPEC)] _BRDFSpec("BRDFSpec",float) = 1.0
        _Specular("Spec",range(0,0.3)) = 0.1
        _SpecularPow("SpecPow",range(0,6)) = 1.5
        
        [Space(15)]
        _SSSColor("SSS颜色",Color) = (1,1,1,1)
    	_MaxAmplitude("_MaxAmplitude",float) = 2.0 //Houdini中设置的最大AmplitudeScale
        _SSSPower("_SSSPower",range(1,4)) = 2.0
        _SSSScale("_SSSScale",range(0.0,0.2)) = 0.05
    	
    	[Space(15)]
    	[NoScaleOffset] _FoamTex("泡沫贴图",2D) = "white" {}
        _FoamParam("XY:Speed Z:Scale W:Strength",vector) = (0.2,0.2,20.0,2.0)
    	
    	[Space(15)]
    	_DistanceParam("X:距离缩放 Y:失效范围",vector) = (0.008,0.25,0,0)
    }
	SubShader
    {
    	Tags
        {
            "RenderType" = "Transparent"
            "Queue"      = "Transparent"
        }
        LOD 100
        
        ZWrite Off

        // ── 顶点位移共享逻辑 (变量 + helper) + 水面 Y 编解码契约 ──
        HLSLINCLUDE
        #include "ShaderLibrary/Ocean/OceanArrayCommon.hlsl"
        #include "ShaderLibrary/Ocean/WaterPostDefine.hlsl"
        ENDHLSL

        // ─────────────── Pass 1: WaterMask ───────────────
        // 输出水面 Y 位置的归一化 mask, 供水下 / 焦散等后处理消费
        Pass
        {
            Name "WaterMask"
            Tags { "LightMode" = "WaterMask" "Queue" = "Transparent" }

            HLSLPROGRAM
            #pragma vertex   vert
            #pragma fragment frag
            #pragma target 3.5

            struct v2f
            {
                float4 positionCS : SV_POSITION;
                float3 positionWS : TEXCOORD0;
            };

            v2f vert(OceanAttributes v)
            {
                v2f o;
                OceanVertexBase b = ComputeOceanDisplacement(v.positionOS.xyz);
                o.positionWS = b.positionWS;
                o.positionCS = TransformWorldToHClip(b.positionWS);
                return o;
            }

            half4 frag(v2f i) : SV_Target
            {
                // 水面 Y 编码到 mask 图 R 通道; 常量与公式定义在 WaterPostDefine.hlsl
                //return half4(1, 0, 0, 1);
                return WATER_Y_ENCODE(i.positionWS.y);
            }
            ENDHLSL
        }

        // ─────────────── Pass 2: UniversalForward ───────────────
	    Pass
		{
            Name "UniversalForward"
            Tags { "LightMode" = "UniversalForward" "Queue" = "Transparent" }

			Cull Off
            
			HLSLPROGRAM
			#pragma vertex   vert
			#pragma fragment frag
			#pragma target 3.5

            #pragma shader_feature_local _ BRDF_SPEC
            #pragma shader_feature_local _ SSR_ON

            #pragma multi_compile _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE _MAIN_LIGHT_SHADOWS_SCREEN

            // Core.hlsl 已由 OceanArrayCommon 引入
            // Lighting.hlsl → RealtimeLights → Shadows → GlobalSamplers.hlsl, 已内含 sampler_LinearRepeat / sampler_LinearClamp
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/DeclareDepthTexture.hlsl"
            // URP grab texture (opaque), 自带 XR 安全的 TEXTURE2D_X 声明 + SampleSceneColor() helper
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/DeclareOpaqueTexture.hlsl"

			struct v2f
			{
				float4 positionCS  : SV_POSITION;
                float4 screenPos   : TEXCOORD1;
                float3 positionWS  : TEXCOORD2;
                half4  normalWS    : TEXCOORD3;   // xyz: normal,    w: viewDir.x
                half4  tangentWS   : TEXCOORD4;   // xyz: tangent,   w: viewDir.y
                half4  bitangentWS : TEXCOORD5;   // xyz: bitangent, w: viewDir.z

				float3 waveParam   : TEXCOORD6;   // x:波高 y:cusp浪尖 z:distanceBlend

				half3  vertexSH    : COLOR0;
			};

            // —— Forward Pass 专属变量 (fragment 消费) ——
            // Sampler 分类策略 (D3D11 上限 16, 本 Pass 约 8~10 slot, 远未打满):
            //   1) Tiling 材质贴图 (_BumpMap / _ReflectionMap / _FoamTex): 走 per-texture SAMPLER
            //      → 支持贴图 Import Settings 的 Filter Mode + Aniso Level (远处水面细节锐度关键)
            //   2) Screen-space RT (_SSRTex): 走全局 sampler_LinearClamp
            //      → 屏幕空间不拉伸, 不需要 Aniso, 共享省 slot
            //   3) _CameraOpaqueTexture: URP DeclareOpaqueTexture.hlsl 提供, SampleSceneColor() 直接用
            half4 _ShallowColor;
            half4 _DeepColor;
            half  _DepthScale;
            half  _ShallowThreshold;
            half  _DeepThreshold;
            half  _FresnelPower;
            half  _VisibilityDensity;

            TEXTURE2D(_BumpMap);        SAMPLER(sampler_BumpMap);
            float4    _BumpMap_ST;
            half      _BumpScale;
            half2     _BumpAnimSpeed;
            half      _NormalDistort;

            TEXTURE2D(_ReflectionMap);  SAMPLER(sampler_ReflectionMap);
            half4     _ReflectionMap_ST;
            half      _ReflectionPow;

            half _Specular;
            half _SpecularPow;

            half4 _SSSColor;
            half  _SSSPower;
            half  _SSSScale;

            TEXTURE2D(_FoamTex);        SAMPLER(sampler_FoamTex);
			half4     _FoamParam;
			#define _FoamSpeed    _FoamParam.xy
			#define _FoamScale    _FoamParam.z
			#define _FoamStrength _FoamParam.w

            TEXTURE2D(_SSRTex); //SSR (screen-space RT, 走 LinearClamp 防边缘 artifact)

			v2f vert(OceanAttributes v)
			{
				v2f o;

                // 1) 位移 (与 WaterMask 完全一致)
                OceanVertexBase b = ComputeOceanDisplacement(v.positionOS.xyz);

                // 2) TBN + 法线采样
                float3 normalWS, tangentWS, bitangentWS;
                ComputeOceanNormalWS(v.normalOS, v.tangentOS,
                                     b.posUV, b.frameIndex, b.waveParam.z,
                                     normalWS, tangentWS, bitangentWS);

                // 3) 组装 v2f
                half3 viewDirWS = normalize(GetWorldSpaceViewDir(b.positionWS)); // 归一化, 防止精度丢失

                o.positionWS   = b.positionWS;
                o.positionCS   = TransformWorldToHClip(b.positionWS);
                o.screenPos    = ComputeScreenPos(o.positionCS);
                o.normalWS     = half4(normalWS,    viewDirWS.x);
                o.tangentWS    = half4(tangentWS,   viewDirWS.y);
                o.bitangentWS  = half4(bitangentWS, viewDirWS.z);
                o.waveParam    = b.waveParam;

                OUTPUT_SH(normalWS, o.vertexSH);
				return o;
			}

			half4 frag (v2f i) : SV_Target
			{
				float2 screenUV = i.screenPos.xy / i.screenPos.w;

				float3 positionWS = i.positionWS.xyz;
				
				float2 sourceUV = (positionWS.zx / _PosUVScale);

				float distanceBlendPS = 1.0 - i.waveParam.z;
                
                half3 viewDirWS = normalize(half3(i.normalWS.w, i.tangentWS.w, i.bitangentWS.w));
                half3x3 tangentToWorld = half3x3(i.tangentWS.xyz, i.bitangentWS.xyz, i.normalWS.xyz);

                float2 bumpUV = sourceUV * _BumpMap_ST.xy;
                float2 bumpUVSpeed = fmod(_Time.y * 0.1 * _BumpAnimSpeed,1000);
                half3 normalTS1 = UnpackNormal(SAMPLE_TEXTURE2D(_BumpMap, sampler_BumpMap, bumpUV + bumpUVSpeed));
                half3 normalTS2 = UnpackNormal(SAMPLE_TEXTURE2D(_BumpMap, sampler_BumpMap, bumpUV * 1.181 - bumpUVSpeed * 0.846)); //解决法线重复
                
                half3 normalTS = normalize(normalTS1 + normalTS2);
                normalTS.xy *= _BumpScale;
                half3 normalWS = TransformTangentToWorld(normalTS,tangentToWorld);
                normalWS = normalize(normalWS);

				float2 refractionDistort = normalTS * max(0.0,_NormalDistort - distanceBlendPS * 0.2) * 0.1; //折射法线扰动
				float2 reflectionDistort = normalTS * (_NormalDistort + distanceBlendPS) * 0.1; //反射法线扰动 随距离增加扰动

                half depthPass = 1.0;
                //过滤水面上物体的折射
                float selfDepth = LinearEyeDepth(i.positionCS.z,_ZBufferParams); //片元positionCS.z 等同于深度图中的值
                float sampleDepth = SampleSceneDepth(screenUV); //深度图采样
                sampleDepth = LinearEyeDepth(sampleDepth,_ZBufferParams); //转换到观察空间的实际线性深度，物理距离精确，防止远处时渐变距离过大
                depthPass = step(selfDepth,sampleDepth); //深度小于水面深度 同时depth需要取反

                float scaleDepth = (sampleDepth - selfDepth) * rcp(_DepthScale);
                float waterDepth1 = smoothstep(0.0,_DeepThreshold,scaleDepth);
                float waterDepth2 = smoothstep(0.0,_ShallowThreshold,waterDepth1);
                half4 waterUnclear = lerp(_ShallowColor,_DeepColor,waterDepth1);
                half4 waterClear = lerp(half4(1.0,1.0,1.0,0.0),_ShallowColor,waterDepth2);
                half4 waterC = lerp(waterClear,waterUnclear,waterDepth2);
                half3 waterColor = waterC.rgb;
                half waterAlpha = waterC.a;

                screenUV += refractionDistort * depthPass; //水面下物体才接收扰动
                // URP helper: 内含 UnityStereoTransformScreenSpaceTex, 且 sampler 是 DeclareOpaqueTexture 自带的 sampler_CameraOpaqueTexture
                half3 refractionCol = SampleSceneColor(screenUV); //折射

                half3 reflectionCol = 0.0; //反射
                
                float2 reflectUV = (reflectionDistort-viewDirWS.xz) * _ReflectionMap_ST.xy + _ReflectionMap_ST.zw;
                half4 reflectionTex = SAMPLE_TEXTURE2D(_ReflectionMap, sampler_ReflectionMap, reflectUV); //反射贴图反射
                reflectionCol += reflectionTex.rgb * reflectionTex.a;
                #if SSR_ON
                half4 ssrCol = SAMPLE_TEXTURE2D(_SSRTex, sampler_LinearClamp, screenUV); //屏幕空间反射
                reflectionCol += ssrCol.rgb;
                #endif
                reflectionCol *= _ReflectionPow;

                float fresnel = pow(1.0 - saturate(dot(viewDirWS,i.normalWS.xyz)),_FresnelPower);
                float waterFactor = fresnel * waterAlpha;

                float4 shadowCoord = TransformWorldToShadowCoord(positionWS);
                Light mainLight = GetMainLight(shadowCoord);
                half lightAttenuation = mainLight.shadowAttenuation * mainLight.distanceAttenuation;

                half3 color = 1.0;
                half alpha = 1.0;

                half3 spec = 0.0;
            #if BRDF_SPEC
                BRDFData brdfdata;
                InitializeBRDFDataDirect(0.0,_Specular,0.9,0.0,1.0,alpha,brdfdata);
                spec = DirectBRDF(brdfdata,normalWS,mainLight.direction,viewDirWS) * mainLight.color;
            #else
                half3 halfDir = normalize(mainLight.direction + viewDirWS);
                half ndotH = max(0,dot(normalWS,halfDir));
                spec = mainLight.color * Pow4(smoothstep(1.0 - _Specular * 0.1,1.0,ndotH));
            #endif
                spec *= _SpecularPow * waterAlpha;
                
                half3 refraction = lerp(refractionCol,1.0,waterFactor); //菲涅尔折射
                half3 reflection = lerp(0.0,reflectionCol,waterFactor); //菲涅尔反射

                //SSS
                float waveHeight = i.waveParam.x;
                float SSSFactor = pow(saturate(dot(i.normalWS,mainLight.direction)) + saturate(dot(viewDirWS,-mainLight.direction)),_SSSPower) * waveHeight;
                half3 SSSEmission = _SSSColor * SSSFactor * _SSSScale * waterAlpha;
                //return SSSFactor;

				//Foam
				half foamFactor = i.waveParam.y * max(0.0,waterAlpha - 0.3) * max(0.0,waveHeight - _DispPow * 0.5); //Temp
				float2 foamUV = sourceUV * _FoamScale + _Time.y * _FoamSpeed;
				half4 foamTex = SAMPLE_TEXTURE2D(_FoamTex, sampler_FoamTex, foamUV);
				half3 foam = foamTex.rgb * foamFactor * _FoamStrength;

                //Fog
                float fogThreshold = 1.0 - exp(-sampleDepth * _VisibilityDensity * 0.01);
                fogThreshold *= waterDepth2; //浅水雾不生效
                waterColor = lerp(waterColor * refraction,waterColor,fogThreshold);

                color = waterColor + (reflection + spec + SSSEmission) * lightAttenuation + foam;

                half3 ambient = i.vertexSH * waterColor * waterAlpha;
                color.rgb += ambient;
                
                return half4(color,1.0);
			}
			ENDHLSL
		}
    }
}
