using System.Collections;
using System.Collections.Generic;
using UnityEditor;
using UnityEngine;
using System;

public class ShaderGUIX : ShaderGUI
{
    protected enum GroupType
    {
        Lv0,
        Lv1,
    }
    
    protected class DrawPropOption
    {
        public string key { get; set; }
        public object value { get; set; }
    }
    
    private GUIStyle groupLv0Style;
    private GUIStyle groupLv1Style;
    
    protected Material material;
    protected Shader shader;
    protected MaterialEditor matEditor;
    protected MaterialProperty[] props;
    protected Dictionary<string, MaterialProperty> propsDic = new Dictionary<string, MaterialProperty>();
    //Static
    protected static Dictionary<string, bool> foldoutDic = new Dictionary<string, bool>();
    
    protected virtual void Init(MaterialEditor materialEditor, MaterialProperty[] properties)
    {
        material = materialEditor.target as Material;
        shader = material.shader;
        matEditor = materialEditor;
        props = properties;
        propsDic.Clear();
        
        groupLv0Style = new GUIStyle(EditorStyles.foldout);
        groupLv0Style.fontStyle = FontStyle.Bold;
        groupLv0Style.fontSize = 13;
        groupLv0Style.alignment = TextAnchor.LowerLeft;
        
        groupLv1Style = new GUIStyle(EditorStyles.foldout);
        groupLv1Style.fontStyle = FontStyle.Bold;
        groupLv1Style.fontSize = 12;
        groupLv1Style.alignment = TextAnchor.LowerLeft;
    }
    
    public int GetInstanceID()
    {
        return material.GetInstanceID();
    }
    
    protected bool AddPropToDic(string propName)
    {
        if (!propsDic.ContainsKey(propName))
        {
            var index = shader.FindPropertyIndex(propName);
            if (index != -1)
            {
                propsDic.Add(propName,FindProperty(propName,props));
            }
            else
            {
                Debug.LogError("ShaderGUIX:属性名[" + propName + "]不存在!");
                return false;
            }
        }

        return true;
    }

    protected MaterialProperty TryGetProp(string propName)
    {
        var result = AddPropToDic(propName);
        return result ? propsDic[propName] : null;
    }
    
    /// <summary>
    /// 仅限于往Vector4中填充float分量时使用
    /// </summary>
    /// <param name="propName"></param>
    /// <param name="paramVec"></param>
    /// <param name="paramIndex"></param>
    /// <param name="label"></param>
    /// <returns></returns>
    protected virtual MaterialProperty DrawProp(string propName, ref Vector4 paramVec,int paramIndex,string label = null,params DrawPropOption[] options)
    {
        var prop = DrawProp(propName, label,options);
        if (paramVec != null && paramIndex >= 0 && paramIndex < 4)
        {
            paramVec[paramIndex] = prop.floatValue;
        }
        return prop;
    }
    
    protected virtual MaterialProperty DrawProp(string propName,string label = null,params DrawPropOption[] options)
    {
        var index = shader.FindPropertyIndex(propName);
        if (index == -1)
        {
            return null;
        }

        bool needClamp = false;
        float min = float.MinValue;
        float max = float.MaxValue;
        foreach (var opt in options)
        {
            if (opt.key == "min")
            {
                needClamp = true;
                min = (float)opt.value;
            }
            
            if (opt.key == "max")
            {
                needClamp = true;
                max = (float)opt.value;
            }
        }
        
        var description = label != null ? label : shader.GetPropertyDescription(index);
        var prop = TryGetProp(propName);
        if (prop != null)
        {
            matEditor.ShaderProperty(prop,description);
            if (needClamp)
            {
                prop.floatValue = Mathf.Clamp(prop.floatValue, min, max);
            }
        }

        return prop;
    }

    //绘制在当前层级下缩进一层的子Prop
    protected virtual MaterialProperty DrawSubProp(string propName, bool isShow = true, string label = null,params DrawPropOption[] options)
    {
        if (isShow)
        {
            EditorGUI.indentLevel++;
            var prop = DrawProp(propName,label,options);
            EditorGUI.indentLevel--;
            return prop;
        }
        return null;
    }

    protected virtual MaterialProperty DrawEnumProp<T>(string propName, ref Vector4 paramVec,int paramIndex,string label = null) where T : Enum
    {
        var prop = DrawEnumProp<T>(propName, label);
        if (paramVec != null && paramIndex >= 0 && paramIndex < 4)
        {
            paramVec[paramIndex] = prop.floatValue;
        }
        return prop;
    }

    /// <summary>
    /// 将prop列为枚举值使用
    /// </summary>
    /// <param name="propName"></param>
    /// <param name="label"></param>
    /// <typeparam name="T"></typeparam>
    /// <returns></returns>
    protected virtual MaterialProperty DrawEnumProp<T>(string propName,string label = null) where T : Enum
    {
        var index = shader.FindPropertyIndex(propName);
        if (index == -1)
        {
            return null;
        }
        
        var description = label != null ? label : shader.GetPropertyDescription(index);
        var prop = TryGetProp(propName);
        if (prop != null)
        {
            var selected = (T)(object)(int)prop.floatValue;
            prop.floatValue = (int)(object)(T)EditorGUILayout.EnumPopup(description, selected);
        }

        return prop;
    }
    

    /// <summary>
    /// 绘制一个组
    /// </summary>
    /// <param name="titleName">组名称</param>
    /// <param name="style">组名称GUIStyle</param>
    /// <param name="drawContent">内部Prop绘制方法</param>
    /// <param name="defaultFoldout">默认折叠状态</param>
    /// <param name="togglePropName">开关Prop名称</param>
    /// <param name="togglePropHidden">开关Prop是否影响内部Prop显示</param>
    protected virtual void DrawGroup(string titleName,GUIStyle style,Action drawContent,bool defaultFoldout = false,
        string togglePropName = null,bool togglePropHidden = false,string toggleKeywordName = null)
    {
        var titleID = titleName + GetInstanceID();
        if (!foldoutDic.ContainsKey(titleID))
        {
            foldoutDic.Add(titleID, defaultFoldout);
        }

        bool foldout = foldoutDic[titleID];
        
        EditorGUILayout.Space();
        EditorGUILayout.BeginHorizontal();

        GUILayout.Space(5);
        foldout = EditorGUILayout.Foldout(foldout, titleName, true,style);
        var showContent = true;
        if (togglePropName != null)
        {
            var prop = TryGetProp(togglePropName);
            if (prop != null)
            {
                var spaceLength = titleName.Length * 5 > 50 ? titleName.Length * 5 + 5 : 50;
                GUILayout.Space(spaceLength);
                var val = prop.floatValue != 0;
                var result = EditorGUILayout.Toggle(val);
                showContent = togglePropHidden ? result : true;
                if (result != val) //值变更时才设置
                {
                    foldout = result;
                    prop.floatValue = result ? 1 : 0;
                    if (toggleKeywordName != null)
                    {
                        material.SetKeywordState(toggleKeywordName,result);
                    }
                }
            }
        }

        GUILayout.FlexibleSpace(); // 将后面的空间撑开
        EditorGUILayout.EndHorizontal();
        EditorGUILayout.Space();

        foldoutDic[titleID] = foldout;

        if (foldout && showContent)
        {
            EditorGUI.indentLevel++;
            drawContent();
            EditorGUI.indentLevel--;
        }
        
        EditorGUILayout.Space();
    }

    protected virtual void DrawGroup(string titleName, GroupType groupType, Action drawContent, bool defaultFoldout = false, 
        string togglePropName = null, bool togglePropHidden = false,string toggleKeywordName = null)
    {
        var groupStyle = groupLv0Style;
        switch (groupType)
        {
            case GroupType.Lv0:
                groupStyle = groupLv0Style;
                break;
            case GroupType.Lv1:
                groupStyle = groupLv1Style;
                break;
        }
        
        DrawGroup(titleName,groupStyle,drawContent,defaultFoldout,togglePropName,togglePropHidden,toggleKeywordName);
    }

    public override void OnGUI(MaterialEditor materialEditor, MaterialProperty[] properties)
    {
        Init(materialEditor,properties);
    }
    
    
    //-------------staticFunc---------------
    protected static DrawPropOption Min(float val)
    {
        return new DrawPropOption() {key = "min", value = val };
    }
    
    protected static DrawPropOption Max(float val)
    {
        return new DrawPropOption() {key = "max", value = val };
    }
}