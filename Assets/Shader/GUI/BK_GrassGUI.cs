using UnityEditor;
using UnityEngine;

// BK/Grass 自定义 GUI
//   - 风格参考: BK_ImpostorGUI.cs (基础设置 + 高级设置 + SwitchBlendMode 联动)
//   - Vector4 打包字段通过分量编辑 helper (DrawVec4Field / DrawVec4Slider) 暴露
//   - 全局参数 (MicroSpeed/MicroFrequency/MicroPower/GrassRenderDist) 由场景脚本注入, GUI 仅提示
public class BK_GrassGUI : ShaderGUIX
{
    enum BlendMode
    {
        Opaque,
        Transparent,
        AlphaTest,
        Custom,
    }

    void DrawProperties()
    {
        DrawGroup("基础设置", GroupType.Lv0, () =>
        {
            DrawProp("_CullMode");
            DrawProp("_BlendMode");
            DrawVec4Slider("_WindFadeParam", 2, "Alpha Cutoff", 0f, 1f);
            matEditor.RenderQueueField();

            DrawGroup("高级设置", GroupType.Lv1, () =>
            {
                DrawProp("_ZWrite");
                DrawProp("_ZTest");
                DrawProp("_SrcMode");
                DrawProp("_DstMode");
                DrawProp("_ColorMask");
                DrawProp("_StencilComp");
                DrawProp("_StencilPass");
                DrawProp("_StencilRef");
            }, false, "_ShowAdvanced", true);
        }, true);

        DrawGroup("主参数", GroupType.Lv0, () =>
        {
            DrawProp("_MainTex",                            "Albedo (a=Alpha)");
            DrawProp("_Normal",                             "Normal");
            DrawVec4Slider("_SurfaceParam", 0, "法线强度",  0f, 1f);
            DrawVec4Slider("_SurfaceParam", 3, "Smoothness", 0f, 1f);
        }, true);

        DrawGroup("颜色变化", GroupType.Lv0, () =>
        {
            DrawProp("_Color01",                                  "Color 01");
            DrawProp("_Color02",                                  "Color 02");
            DrawProp("_Noise",                                    "Noise");
            DrawVec4Slider("_SurfaceParam", 2, "颜色变化强度",    0f, 1f);
            DrawVec4Field ("_SurfaceParam", 1, "Noise 世界缩放",  0f, 50f);
        }, true);

        DrawGroup("UV 模式", GroupType.Lv0, () =>
        {
            DrawProp("_NormalWorldSpaceUVs", "Normal 使用世界 UV");
            DrawProp("_NoiseWorldSpaceUVs",  "Noise 使用世界 UV");
        }, true);

        DrawGroup("风 (本地)", GroupType.Lv0, () =>
        {
            DrawVec4Field("_WindFadeParam", 0, "风强度倍数", 0f, 10f);
            EditorGUILayout.HelpBox(
                "MicroSpeed / MicroFrequency / MicroPower / GrassRenderDist\n" +
                "由场景脚本通过 Shader.SetGlobalFloat 全局注入。",
                MessageType.Info);
        }, true);

        DrawGroup("距离衰减", GroupType.Lv0, () =>
        {
            DrawVec4Slider("_WindFadeParam", 1, "DepthFade 倍数", 0f, 5f);
        }, true);
    }

    // BlendMode 切换时自动改 _SrcMode / _DstMode / _ZWrite / renderQueue
    // Custom 模式下不改, 美术可在 "高级设置" 里手动配置
    void SwitchBlendMode()
    {
        var bmProp = TryGetProp("_BlendMode");
        var srcP   = TryGetProp("_SrcMode");
        var dstP   = TryGetProp("_DstMode");
        var zwP    = TryGetProp("_ZWrite");
        if (bmProp == null) return;

        var bm = (BlendMode)bmProp.floatValue;
        switch (bm)
        {
            case BlendMode.Opaque:
                srcP.floatValue = (float)UnityEngine.Rendering.BlendMode.One;
                dstP.floatValue = (float)UnityEngine.Rendering.BlendMode.Zero;
                zwP.floatValue  = 1;
                material.renderQueue = 2000;
                break;
            case BlendMode.Transparent:
                srcP.floatValue = (float)UnityEngine.Rendering.BlendMode.SrcAlpha;
                dstP.floatValue = (float)UnityEngine.Rendering.BlendMode.OneMinusSrcAlpha;
                zwP.floatValue  = 0;
                material.renderQueue = 3000;
                break;
            case BlendMode.AlphaTest:
                srcP.floatValue = (float)UnityEngine.Rendering.BlendMode.One;
                dstP.floatValue = (float)UnityEngine.Rendering.BlendMode.Zero;
                zwP.floatValue  = 1;
                material.renderQueue = 2450;
                break;
            case BlendMode.Custom:
                break;
        }
    }

    // ───── Vector4 分量编辑工具 ─────

    protected MaterialProperty DrawVec4Field(string vecPropName, int componentIndex, string label,
        float min = float.MinValue, float max = float.MaxValue)
    {
        var prop = TryGetProp(vecPropName);
        if (prop == null || componentIndex < 0 || componentIndex >= 4) return prop;

        EditorGUI.BeginChangeCheck();
        Vector4 v = prop.vectorValue;
        float newVal = EditorGUILayout.FloatField(label, v[componentIndex]);
        if (EditorGUI.EndChangeCheck())
        {
            newVal = Mathf.Clamp(newVal, min, max);
            v[componentIndex] = newVal;
            prop.vectorValue = v;
        }
        return prop;
    }

    protected MaterialProperty DrawVec4Slider(string vecPropName, int componentIndex, string label,
        float min, float max)
    {
        var prop = TryGetProp(vecPropName);
        if (prop == null || componentIndex < 0 || componentIndex >= 4) return prop;

        EditorGUI.BeginChangeCheck();
        Vector4 v = prop.vectorValue;
        float newVal = EditorGUILayout.Slider(label, v[componentIndex], min, max);
        if (EditorGUI.EndChangeCheck())
        {
            v[componentIndex] = newVal;
            prop.vectorValue = v;
        }
        return prop;
    }

    public override void OnGUI(MaterialEditor materialEditor, MaterialProperty[] properties)
    {
        base.OnGUI(materialEditor, properties);
        SwitchBlendMode();
        DrawProperties();
    }
}
