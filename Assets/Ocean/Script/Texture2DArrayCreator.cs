#if UNITY_EDITOR
using System.Collections.Generic;
using UnityEngine;
using UnityEditor;
using System.IO;
using System.Linq;

public class Texture2DArrayCreator
{
    
    [MenuItem("Assets/生成 Texture2DArray", true)]
    static bool ValidateGenerate()
    {
        string path = AssetDatabase.GetAssetPath(Selection.activeObject);
        return AssetDatabase.IsValidFolder(path);
    }
    
    [MenuItem("Assets/生成 Texture2DArray")]
    static void GenerateTexture2DArray()
    {
        string folderPath = AssetDatabase.GetAssetPath(Selection.activeObject);
        List<string> files = Directory.GetFiles(folderPath, "*.*", SearchOption.TopDirectoryOnly)
            .Where(f => f.EndsWith(".png") || f.EndsWith(".jpg") || f.EndsWith(".exr"))
            .ToList();

        if (files.Count == 0)
        {
            EditorUtility.DisplayDialog("提示", "文件夹中没有找到图片！", "确认");
            return;
        }
        
        //根据命名重排序
        files.Sort((a, b) =>
        {
            return EditorUtility.NaturalCompare(a, b);
        });

        // 加载第一张图，获取尺寸和格式
        Texture2D firstTex = AssetDatabase.LoadAssetAtPath<Texture2D>(files[0].Replace(Application.dataPath, "Assets"));
        int width = firstTex.width;
        int height = firstTex.height;
        TextureFormat format = firstTex.format;

        Texture2DArray texArray = new Texture2DArray(width, height, files.Count, format, true, false);
        texArray.wrapMode = firstTex.wrapMode;
        texArray.filterMode = firstTex.filterMode;

        for (int i = 0; i < files.Count; i++)
        {
            string assetPath = files[i].Replace(Application.dataPath, "Assets");
            Texture2D tex = AssetDatabase.LoadAssetAtPath<Texture2D>(assetPath);

            if (tex.width != width || tex.height != height)
            {
                Debug.LogError($"图片尺寸不一致: {assetPath}");
                return;
            }

            for (int m = 0; m < tex.mipmapCount; m++)
                Graphics.CopyTexture(tex, 0, m, texArray, i, m);
        }

        texArray.Apply();

        string savePath = folderPath + "/Texture2DArray.asset";
        AssetDatabase.CreateAsset(texArray, savePath);
        AssetDatabase.SaveAssets();

        Debug.Log($"Texture2DArray 生成完成: {savePath}");
        EditorUtility.DisplayDialog("提示", "Texture2DArray 生成完成", "确认");
    }
    
    //[MenuItem("Tools/Create Texture2DArray From Selection")]
    static void CreateArray()
    {
        var textures = Selection.GetFiltered<Texture2D>(SelectionMode.Assets);
        if (textures.Length == 0)
        {
            Debug.LogError("请先选择若干 Texture2D 资源！");
            return;
        }

        //根据名称重排序
        textures = textures.OrderBy(t => AssetDatabase.GetAssetPath(t).ToLower()).ToArray();

        Texture2D firstFrame = textures[0];
        
        // 假设所有帧尺寸一致
        int width = firstFrame.width;
        int height = firstFrame.height;
        TextureFormat format = firstFrame.format;

        Texture2DArray texArray = new Texture2DArray(width, height, textures.Length, format, true, false);
        texArray.wrapMode = firstFrame.wrapMode;
        texArray.filterMode = firstFrame.filterMode;

        for (int i = 0; i < textures.Length; i++)
        {
            Graphics.CopyTexture(textures[i], 0, 0, texArray, i, 0);
        }

        string path = EditorUtility.SaveFilePanelInProject("保存 Texture2DArray", "NewTexture2DArray", "asset", "选择保存路径");
        if (!string.IsNullOrEmpty(path))
        {
            AssetDatabase.CreateAsset(texArray, path);
            AssetDatabase.SaveAssets();
            Debug.Log($"Texture2DArray 已保存: {path}");
        }
    }
}
#endif