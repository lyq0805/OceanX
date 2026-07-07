Shader "Hidden/UnderWater/WaterPost"
{
    // 后处理: 用 4 corners 法在 vert 里得到当前像素 "近裁切面世界坐标"
    //         用 worldPos.xz 采样 _WaterMask_G 拿到 "近裁切面位置上的水面高度"
    //         若 水面高度 > 近平面 Y 即视为该像素方向上水位高于近平面 -> 在水下
    Properties
    {
        //_MainTex ("Main", 2D) = "white" {}
    }

    SubShader
    {
        Tags
        {
            "RenderType"     = "Opaque"
            "RenderPipeline" = "UniversalPipeline"
        }

        ZWrite Off
        Cull Off
        ZTest Always

        Pass
        {
            Name "WaterPost"

            HLSLPROGRAM
            #pragma vertex   Vert
            #pragma fragment Frag

            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/DeclareDepthTexture.hlsl"
            #include "Packages/com.unity.render-pipelines.core/ShaderLibrary/GlobalSamplers.hlsl"
            #include "ShaderLibrary/Ocean/WaterPostDefine.hlsl"

            // ── URP 14 Blitter API 契约 (由 ScriptableRenderPass.Blit(cmd, ref renderingData, mat, pass) 驱动) ──
            // 源纹理 TEXTURE2D_X: XR/VR 下自动切换为 TextureArray 每眼一片
            // _BlitScaleBias.xy: UV scale, .zw: UV bias, 修正 RT flip / partial RT 采样
            TEXTURE2D_X(_BlitTexture);
            float4     _BlitScaleBias;

            TEXTURE2D(_WaterMask_G); SAMPLER(sampler_WaterMask_G);
            // 焦散贴图 (灰度, R 通道使用); 未指定时由 Pass 注入 blackTexture, 不会产生亮斑
            TEXTURE2D(_CausticsTex); SAMPLER(sampler_CausticsTex);
            // 焦散扰动贴图 (RG 通道作偏移向量, shader 内 (rg - 0.5) * 2 重映射到 [-1,1])
            // 未指定时 Pass 注入 grayTexture (RG=0.5 → 偏移 0, 相当于无扰动)
            TEXTURE2D(_CausticsDistortTex); SAMPLER(sampler_CausticsDistortTex);

            // —— PostPass 自身系统级变量 ——
            // 由 C# 端传入: 近平面 4 个角的世界坐标 (顺序 BL/BR/TL/TR, 对应 viewport (0,0)/(1,0)/(0,1)/(1,1))
            float4 _UW_FrustumCornersWS[4];
            // 俯视 RT 的世界 XZ 覆盖矩形 (minX, minZ, sizeX, sizeZ), 用于把世界 XZ 映射到 _WaterMask_G 的 UV
            float4 _CamXZRect;

            // —— UnderWaterVolume 注入: 同功能参数打包为 Vector4, 下方用 #define 还原语义别名 ——
            half4 _UW_UnderTint;          // 水下叠色 (RGBA, linear)
            half4 _UW_WaterThicknessCol;  // 水线颜色 (RGBA, linear); a 通道作整体强度

            half4 _UW_UnderParam;
            #define _UW_UnderStrength        _UW_UnderParam.x   // 水下染色强度 0..1
            #define _UW_WaterThickness       _UW_UnderParam.y   // 水线实心半宽 (米)
            #define _UW_WaterThicknessSmooth _UW_UnderParam.z   // 水线羽化宽度 (米)

            half4 _UW_VisibilityParam;
            #define _UW_VisibilityDensity          _UW_VisibilityParam.x   // 雾密度 = 1/能见度距离
            #define _UW_VisibilityStrength         _UW_VisibilityParam.y   // 能见度强度 0..1
            // 水上能见度系数: 相机在水上看水下物体时, 用"物体潜没深度 × 此系数"作为雾距
            //   物理上光线经水面折射/反射, 单位潜没深度产生的雾比水下直视弱, 通常 < 1
            //   0=水上完全不出雾, 水下物体清晰可见; 1=与水下直视等强度雾
            #define _UW_AboveWaterVisibilityScale  _UW_VisibilityParam.z

            half4 _CausticsParam;
            #define _CausticsScale           _CausticsParam.x   // 焦散贴图缩放 (= 1/tile_size, C# 端已乘 0.01)
            #define _CausticsPow             _CausticsParam.y   // 焦散 pow 指数
            #define _CausticsStrength        _CausticsParam.z   // 焦散整体强度

            half4 _CausticsFlowDepth;
            #define _CausticsFlow            _CausticsFlowDepth.xy   // 焦散流动速度 (米/秒)
            #define _CausticsStartDepth      _CausticsFlowDepth.z    // 焦散起始深度 (米)
            #define _CausticsEndDepth        _CausticsFlowDepth.w    // 焦散结束深度 (米)

            half4 _CausticsExtraParam;
            #define _CausticsSurfaceAtten    _CausticsExtraParam.x   // 焦散水面衰减; 相机在水外时焦散整体倍数 0..1
            #define _CausticsColorMix        _CausticsExtraParam.y   // 焦散颜色混合; 0=白光, 1=UnderTint

            half4 _CausticsDistortParam;
            #define _CausticsDistortFlow     _CausticsDistortParam.xy   // 焦散扰动流动速度
            #define _CausticsDistortScale    _CausticsDistortParam.z    // 焦散扰动贴图缩放
            #define _CausticsDistortStrength _CausticsDistortParam.w    // 焦散扰动强度

            // ── Attributes: 参考 Blit.hlsl, GLES 走传统 POSITION/TEXCOORD, 非 GLES 走 SV_VertexID ──
            struct Attributes
            {
            #if SHADER_API_GLES
                float4 positionOS : POSITION;
                float2 uv         : TEXCOORD0;
            #else
                uint vertexID : SV_VertexID;
            #endif
                UNITY_VERTEX_INPUT_INSTANCE_ID
            };

            struct Varyings
            {
                float4 posCS     : SV_POSITION;
                float2 uv        : TEXCOORD0;   // 已应用 _BlitScaleBias, 供 _BlitTexture / SampleSceneDepth 共用
                float3 nearPosWS : TEXCOORD1;   // 当前像素对应的近裁切面世界坐标 (由 4 corners 插值)
                UNITY_VERTEX_OUTPUT_STEREO
            };

            Varyings Vert(Attributes input)
            {
                Varyings o;
                UNITY_SETUP_INSTANCE_ID(input);
                UNITY_INITIALIZE_VERTEX_OUTPUT_STEREO(o);

                // 生成全屏三角形几何 (Blitter 驱动, positionCS 已在 clip space)
            #if SHADER_API_GLES
                float4 pos    = input.positionOS;
                float2 rawUV  = input.uv;
            #else
                float4 pos    = GetFullScreenTriangleVertexPosition(input.vertexID);
                float2 rawUV  = GetFullScreenTriangleTexCoord(input.vertexID);
            #endif

                o.posCS = pos;
                o.uv    = rawUV * _BlitScaleBias.xy + _BlitScaleBias.zw;

                // rawUV 直接对应 camera viewport 空间 (BL=(0,0), TR=(1,1)), 与 C# 侧
                // camera.ViewportToWorldPoint 计算的 _UW_FrustumCornersWS 完全一致, 用它插值
                float3 bottom = lerp(_UW_FrustumCornersWS[0].xyz, _UW_FrustumCornersWS[1].xyz, rawUV.x); // BL→BR
                float3 top    = lerp(_UW_FrustumCornersWS[2].xyz, _UW_FrustumCornersWS[3].xyz, rawUV.x); // TL→TR
                o.nearPosWS   = lerp(bottom, top, rawUV.y);                                              // bottom→top
                return o;
            }

            half4 Frag(Varyings i) : SV_Target
            {
                UNITY_SETUP_STEREO_EYE_INDEX_POST_VERTEX(i);

                half4 mainCol = SAMPLE_TEXTURE2D_X(_BlitTexture, sampler_LinearClamp, i.uv);
                //return half4(1, 0, 0, 1);

                float3 nearPosWS = i.nearPosWS;

                // 近平面世界 XZ -> 俯视 RT 的 UV
                float2 maskUV = (nearPosWS.xz - _CamXZRect.xy) / _CamXZRect.zw;

                // 仅在覆盖范围内才有效, 越界视为 "无水"
                // bool inArea = (maskUV.x >= 0.0) && (maskUV.x <= 1.0)
                //            && (maskUV.y >= 0.0) && (maskUV.y <= 1.0);

                // 取该位置的水面高度 (R16_UNorm 的 R 通道, 值域 [0,1], 反解回世界 Y)
                float waterYPercent = SAMPLE_TEXTURE2D(_WaterMask_G, sampler_WaterMask_G, maskUV).r;
                // 采样贴图值为0, 直接返回原始颜色
                if(waterYPercent < HALF_MIN)
                {
                    return mainCol;
                }
                //bool inMask = waterYPercent >= HALF_MIN;
                // 反解算法定义在 WaterPostDefine.hlsl, 与 Ocean_Array WaterMask Pass 编码严格对齐
                float waterY = WATER_Y_DECODE(waterYPercent);

                // 水面高于近平面 -> 该像素方向上水位高于近裁切面 -> 视为水下
                float heightDeff = waterY - nearPosWS.y;
                float waterThreshold = step(0,heightDeff);

                // 视空间线性深度 (米); URP 的 LinearEyeDepth 已处理 reversed-Z
                float rawDepth = SampleSceneDepth(i.uv);
                float linearD  = LinearEyeDepth(rawDepth, _ZBufferParams);
                float linear01D = Linear01Depth(rawDepth, _ZBufferParams);
                // 还原世界坐标，根据平台先处理深度
            #if !defined(UNITY_REVERSED_Z)
                rawDepth = lerp(UNITY_NEAR_CLIP_VALUE, 1, rawDepth);
            #endif
                float3 positionWS = ComputeWorldSpacePosition(i.uv, rawDepth, UNITY_MATRIX_I_VP);
                
                half3 waterPostColor = mainCol.rgb * lerp(1.0, _UW_UnderTint.rgb, waterThreshold * _UW_UnderStrength);
                
                // ============= 焦散 =============
                // 天空盒剔除: 天空盒像素 rawDepth = far plane (reversed-Z 下 ≈ 0), Linear01Depth 归一化后接近 1
                float notSky    = step(linear01D, 0.999); // 1=不是天空盒, 0=天空盒
                float waterDepth = max(0.0, waterY - positionWS.y);
                // 分段 smoothstep: 0→Start 淡入, Start→End 淡出 (倒置 edge 参数等价于 1-smoothstep, 省一次减法)
                float causticsMaxDepth = (_CausticsStartDepth + _CausticsEndDepth) * 0.5;
                float causticsDepthAtten = smoothstep(_CausticsStartDepth, causticsMaxDepth, waterDepth)
                                         * smoothstep(_CausticsEndDepth,   causticsMaxDepth, waterDepth);
                float causticsMask = causticsDepthAtten * notSky;

                float2 causticsDistortUV = positionWS.xz * _CausticsDistortScale + frac(_CausticsDistortFlow * _Time.y);
                half causticsDistort = SAMPLE_TEXTURE2D(_CausticsDistortTex, sampler_CausticsDistortTex, causticsDistortUV).r;

                float2 causticsUV = positionWS.xz * _CausticsScale + frac(_CausticsFlow * _Time.y);
                causticsUV += causticsDistort * _CausticsDistortStrength;
                half4 causticsTex = SAMPLE_TEXTURE2D(_CausticsTex, sampler_CausticsTex, causticsUV);
                half causticsIntensity = pow(causticsTex.r, _CausticsPow) * _CausticsStrength * causticsMask;
                // 焦散颜色 = lerp(白光, 水色, ColorMix); 0=纯白光 (清水/泳池), 1=纯水色 (浑水/深海)
                half3 causticsCol = lerp(half3(1.0, 1.0, 1.0), _UW_UnderTint.rgb, _CausticsColorMix) * causticsIntensity;
                // 水面衰减: 水下 (waterThreshold=1) 全强度, 水外 (=0) 乘 SurfaceAtten
                // 物理: 水面折射/反射削弱了从水外看到的焦散
                waterPostColor += causticsCol * lerp(_CausticsSurfaceAtten, 1.0, waterThreshold);

                // ============ 水底雾 (能见度) ============
                // Beer-Lambert: fog ∈ [0,1], 越远越接近 1; 天空盒 depth=far -> fog≈1, 完全变雾色 (水下看不到天, 正确)
                //   水下 (waterThreshold=1): fogDistance = 视线深度 linearD (雾随视线远近渐变)
                //   水上 (waterThreshold=0): fogDistance = 物体潜没深度 × 水上能见度系数 (雾随水下物体潜没深度渐变)
                float fogDistance = waterThreshold > 0 ? linearD : (waterDepth * _UW_AboveWaterVisibilityScale);
                float fogThreshold = 1.0 - exp(-fogDistance * _UW_VisibilityDensity); //指数模型
                // 整体强度缩放 (水上 / 水下都受影响)
                fogThreshold = saturate(fogThreshold * _UW_VisibilityStrength);

                // 远处把已染色的颜色推向 UnderTint (雾色与近染色保持一致)
                // 注: 近处水线高光因 fog 极小几乎不衰减; 远处水线会随场景一起被雾化, 物理正确
                waterPostColor = lerp(waterPostColor, _UW_UnderTint.rgb, fogThreshold);
                
                // ============ 吃水线 ============
                // 实心区位于水下侧 [0, T], 两端各 S 米软化 (上端可越过水面进水上侧)
                float upRise   = smoothstep(-_UW_WaterThicknessSmooth, 0.0, heightDeff);
                float downFall = 1.0 - smoothstep(_UW_WaterThickness, _UW_WaterThickness + _UW_WaterThicknessSmooth, heightDeff);
                float waterThickness = upRise * downFall * _UW_WaterThicknessCol.a;
                waterPostColor = lerp(waterPostColor, _UW_WaterThicknessCol.rgb, waterThickness);

                half3 finalCol = waterPostColor.rgb;
                
                return half4(finalCol.rgb, 1.0);
            }
            ENDHLSL
        }
    }

    Fallback Off
}
