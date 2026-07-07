using System.Collections;
using System.Collections.Generic;
using UnityEngine;

//渲染方法支持类
public static class RenderHelper
{
    /// <summary>
    /// 求 "视椎体 4 条角射线" 与 "水平面 y = planeHeight" 的交点 XZ 包围盒 (AABB)
    /// 法线默认 +Y, t = (planeHeight - O.y) / D.y
    /// 射线平行水平面 / 交点在背面时, 用 maxDistance 沿水平方向退化, 保证 4 个交点都有效
    /// 透视 / 正交相机均支持; 纯数学; 不分配堆内存
    /// </summary>
    /// <param name="cam">相机</param>
    /// <param name="planeHeight">水平面世界 Y 坐标</param>
    /// <param name="maxDistance">射线退化时的水平延伸距离 (米)</param>
    /// <returns>Vector4(minX, minZ, maxX, maxZ) - .xy = AABB 左下角, .zw = AABB 右上角</returns>
    public static Vector4 GetFrustumPlaneXZBounds(
        Camera cam,
        float planeHeight,
        float maxDistance = 1000f)
    {
        Transform t      = cam.transform;
        Vector3 camPos   = t.position;
        Vector3 camRight = t.right;
        Vector3 camUp    = t.up;
        Vector3 camFwd   = t.forward;

        Vector3 dBL, dBR, dTR, dTL;
        Vector3 oBL, oBR, oTR, oTL;

        if (cam.orthographic)
        {
            // 正交: 4 条平行射线, 方向 = camFwd, 起点是视口 4 角
            float halfH = cam.orthographicSize;
            float halfW = halfH * cam.aspect;
            Vector3 rX  = camRight * halfW;
            Vector3 uY  = camUp    * halfH;
            oBL = camPos - rX - uY;
            oBR = camPos + rX - uY;
            oTR = camPos + rX + uY;
            oTL = camPos - rX + uY;
            dBL = dBR = dTR = dTL = camFwd;
        }
        else
        {
            // 透视: 4 条射线共起点 = camPos, 方向由 垂直FOV + 宽高比 推导
            float halfTanY = Mathf.Tan(cam.fieldOfView * 0.5f * Mathf.Deg2Rad);
            float halfTanX = halfTanY * cam.aspect;
            Vector3 rX = camRight * halfTanX;
            Vector3 uY = camUp    * halfTanY;
            dBL = camFwd - rX - uY;
            dBR = camFwd + rX - uY;
            dTR = camFwd + rX + uY;
            dTL = camFwd - rX + uY;
            oBL = oBR = oTR = oTL = camPos;
        }

        // 直接累积 min/max, 不保存中间 Vector3 交点; 只算 XZ, Y 整段省掉
        float minX = float.MaxValue, minZ = float.MaxValue;
        float maxX = float.MinValue, maxZ = float.MinValue;

        AccumulateXZ(oBL, dBL, planeHeight, maxDistance, ref minX, ref minZ, ref maxX, ref maxZ);
        AccumulateXZ(oBR, dBR, planeHeight, maxDistance, ref minX, ref minZ, ref maxX, ref maxZ);
        AccumulateXZ(oTR, dTR, planeHeight, maxDistance, ref minX, ref minZ, ref maxX, ref maxZ);
        AccumulateXZ(oTL, dTL, planeHeight, maxDistance, ref minX, ref minZ, ref maxX, ref maxZ);

        return new Vector4(minX, minZ, maxX, maxZ);
    }

    /// <summary>
    /// 射线-水平面求交, 直接更新 XZ 上的 min/max (不构造 Vector3 hit)
    /// 平行 (|D.y| &lt; eps) 或 t &lt; 0 时按水平方向退化 maxDistance
    /// </summary>
    static void AccumulateXZ(
        in Vector3 origin, in Vector3 dir,
        float planeHeight, float maxDistance,
        ref float minX, ref float minZ,
        ref float maxX, ref float maxZ)
    {
        float hitX, hitZ;
        float dy = dir.y;

        if (dy < 1e-6f && dy > -1e-6f)
        {
            // 平行水平面 -> 沿水平分量延伸 maxDistance
            ExtendHorizontalXZ(origin, dir, maxDistance, out hitX, out hitZ);
        }
        else
        {
            float t = (planeHeight - origin.y) / dy;
            if (t < 0f)
            {
                // 平面在射线背后 -> 同样退化
                ExtendHorizontalXZ(origin, dir, maxDistance, out hitX, out hitZ);
            }
            else
            {
                hitX = origin.x + dir.x * t;
                hitZ = origin.z + dir.z * t;
            }
        }

        // 内联 min/max, 比 Mathf.Min/Max 省一次方法调用
        if (hitX < minX) minX = hitX;
        if (hitX > maxX) maxX = hitX;
        if (hitZ < minZ) minZ = hitZ;
        if (hitZ > maxZ) maxZ = hitZ;
    }

    /// <summary>
    /// 沿 dir 的水平分量 (xz) 归一化方向, 从 origin 延伸 maxDistance, 仅输出 X/Z
    /// </summary>
    static void ExtendHorizontalXZ(
        in Vector3 origin, in Vector3 dir,
        float maxDistance,
        out float x, out float z)
    {
        float lenSq = dir.x * dir.x + dir.z * dir.z;
        // 极端: dir 几乎竖直且 |dy|<eps 同时成立 (理论不可能), 兜底为 origin 的水平投影
        if (lenSq < 1e-12f)
        {
            x = origin.x;
            z = origin.z;
            return;
        }
        float invLen = 1f / Mathf.Sqrt(lenSq);
        x = origin.x + dir.x * invLen * maxDistance;
        z = origin.z + dir.z * invLen * maxDistance;
    }
}
