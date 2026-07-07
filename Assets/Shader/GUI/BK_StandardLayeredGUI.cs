using UnityEditor;
using UnityEngine;

// BK/StandardLayered 自定义 GUI
//   - 风格参考: MatCapGUI.cs / BK_ImpostorGUI.cs (基础设置 + 高级设置 + SwitchBlendMode 联动)
//   - Vector4 打包字段通过 DrawVec4Field/DrawVec4Slider 分量编辑
public class BK_StandardLayeredGUI : ShaderGUIX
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

        DrawGroup("Mesh Maps (Base 层)", GroupType.Lv0, () =>
        {
            DrawProp("_Color",                                "主色");
            DrawProp("_MainTex",                              "Albedo");
            DrawProp("_BumpMap",                              "Normal");
            DrawVec4Slider("_BaseMROSParam", 0, "法线强度",   0f, 1f);
            DrawProp("_MetallicGlossMap",                     "MROS (R/G/A)");
            DrawVec4Slider("_BaseMROSParam", 1, "Metallic 偏移",   0f, 1f);
            DrawVec4Slider("_BaseMROSParam", 2, "Smoothness 乘数", 0f, 4f);
            DrawVec4Slider("_BaseMROSParam", 3, "Occlusion 强度",  0f, 4f);
        }, true);

        DrawGroup("Layer (混合控制)", GroupType.Lv0, () =>
        {
            var useVC = DrawProp("_UseVertexColor", "使用顶点色 (否则用 Detail 法线 Y)");
            if (useVC != null && useVC.floatValue > 0.5f)
            {
                DrawSubProp("_VertexColorChannel", true, "顶点色通道");
            }
            DrawVec4Slider("_LayerCtrlParam", 0, "Power (混合强度偏移)", 0f, 1f);
            DrawVec4Slider("_LayerCtrlParam", 1, "Threshold (锐度)",    0f, 50f);
            DrawVec4Field ("_LayerCtrlParam", 2, "Position (输入 pow)", 0f, 10f);
            DrawVec4Field ("_LayerCtrlParam", 3, "Contrast (对比度)",   0f, 10f);
        }, true);

        DrawGroup("Layer Maps (Detail 层)", GroupType.Lv0, () =>
        {
            DrawProp("_2ndColor",                                 "Detail 主色 (a=BlendAlpha 强度)");
            DrawProp("_DetailAlbedo",                             "Detail Albedo");
            DrawProp("_DetailNormalMap",                          "Detail Normal");
            DrawVec4Slider("_DetailParam", 2, "Detail 法线强度",  0f, 1f);
            DrawProp("_DetailMetallicGlossMap",                   "Detail MROS (R/G/A)");
            DrawVec4Field ("_DetailParam", 0, "Tiling (Detail UV 缩放)", 0f, 100f);
            DrawVec4Slider("_DetailParam", 1, "BlendPower (法线注入强度)", 0f, 1f);
        }, true);
    }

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

    // ───── Vector4 分量编辑工具 (与 BK_ImpostorGUI 一致, 后续建议下沉到 ShaderGUIX 基类) ─────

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
