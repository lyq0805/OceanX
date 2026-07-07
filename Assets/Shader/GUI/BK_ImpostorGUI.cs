using UnityEditor;
using UnityEngine;

// BK/Impostor 自定义 GUI
//   - 风格参考: MatCapGUI.cs (基础设置 + 高级设置 + SwitchBlendMode 联动)
//   - Vector4 打包字段通过分量编辑 helper (DrawVec4Field / DrawVec4Slider) 暴露
//   - 全局风参数 (WindSpeed/WindPower/WindBursts*) 由场景风系统注入, GUI 仅提示
public class BK_ImpostorGUI : ShaderGUIX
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
            DrawVec4Slider("_HideParam", 1, "Alpha Cutoff", 0f, 1f);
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
            DrawProp("_MainColor",                            "主色 (a=变色范围)");
            DrawProp("_Diffuse",                              "Diffuse");
            DrawProp("_Normal",                               "Normal");
            DrawVec4Slider("_HideParam", 3, "法线强度",       0f, 1f);
            DrawProp("_Mask",                                 "Mask (G=Occlusion, B=ColorVar)");
            DrawVec4Slider("_HideParam", 2, "顶点遮蔽强度",   0f, 4f);
        }, true);

        DrawGroup("颜色梯度", GroupType.Lv0, () =>
        {
            DrawProp("_GradientColor",                                  "梯度色");
            DrawProp("_InvertGradient",                                 "反转梯度");
            DrawVec4Slider("_GradientParam", 0, "梯度斜率 (Falloff)",   0.01f, 5f);
            DrawVec4Slider("_GradientParam", 1, "梯度中点 (Position)",  0f, 1f);
        }, true);

        DrawGroup("颜色变化", GroupType.Lv0, () =>
        {
            DrawProp("_ColorVariation",                                  "变化色");
            DrawProp("_ColorVariationNoise",                             "Noise 贴图");
            DrawVec4Slider("_ColorVariationParam", 0, "变化强度",        0f, 1f);
            DrawVec4Field ("_ColorVariationParam", 1, "Noise 缩放",      0f, 5f);
        }, true);

        DrawGroup("风 (本地)", GroupType.Lv0, () =>
        {
            DrawVec4Field("_WindLocalParam", 0, "风强度倍数",   0f, 10f);
            DrawVec4Field("_WindLocalParam", 1, "树干刚度",     0f, 10f);
            DrawVec4Field("_WindLocalParam", 2, "树干对比度",   0f, 50f);
            EditorGUILayout.HelpBox(
                "WindSpeed / WindPower / WindBurstsSpeed / WindBurstsScale / WindBurstsPower\n" +
                "由场景风系统通过 Shader.SetGlobalFloat 全局注入。",
                MessageType.Info);
        }, true);

        DrawGroup("HideSides Dither", GroupType.Lv0, () =>
        {
            DrawVec4Slider("_HideParam", 0, "HidePower", 0f, 10f);
        }, true, "_HideSides", true, "_HIDESIDES_ON");

        DrawGroup("Translucency (SSS)", GroupType.Lv0, () =>
        {
            DrawVec4Slider("_TransParam0", 0, "总强度",          0f, 50f);
            DrawVec4Slider("_TransParam0", 1, "法线扰动",        0f, 1f);
            DrawVec4Slider("_TransParam0", 2, "散射衰减",        1f, 50f);
            DrawVec4Slider("_TransParam0", 3, "直接光贡献",      0f, 1f);
            DrawVec4Slider("_TransParam1", 0, "间接光贡献",      0f, 1f);
            DrawVec4Slider("_TransParam1", 1, "阴影对透光影响",  0f, 1f);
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
