using UnityEngine;

public static class MaterialExtension
{
    public static void SetKeywordState(this Material material, string keywordName, bool enable)
    {
        if (enable)
        {
            material.EnableKeyword(keywordName);
        }
        else
        {
            material.DisableKeyword(keywordName);
        }
    }
}
