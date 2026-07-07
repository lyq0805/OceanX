using System.Collections.Generic;
using UnityEngine;
using UnityEngine.Rendering;

// ══════════════════════════════════════════════════════════════════
// OceanMeshRegistry
//   DrawOceanMesh 每帧 BeginCameraRendering 里把 (mesh, matrix, mat) 塞进来
//   UnderWaterPostPass 从这里读, 在 WaterMask Pass 里用 cmd.DrawMesh 手绘,
//   完全绕开 Graphics.DrawMesh 的"提交时按主 cam 视锥 AABB 前置剔除"逻辑
//   (那套剔除会让 cam 水下低头时水面 mesh 落榜, WaterMask RT 变空)
//
// 结构:
//   按 Camera 分 list, 支持多 cam (Scene + Game); 每帧首次 Register 时统一清空
// ══════════════════════════════════════════════════════════════════
public static class OceanMeshRegistry
{
    public struct Item
    {
        public Mesh       mesh;
        public Matrix4x4  matrix;
        public Material   mat;
    }

    private static readonly Dictionary<Camera, List<Item>> _byCam = new Dictionary<Camera, List<Item>>();
    private static int _lastFrame = int.MinValue;

    public static void Register(Camera cam, Mesh mesh, Matrix4x4 matrix, Material mat)
    {
        if (cam == null || mesh == null || mat == null) return;

        // 跨帧统一清空 (所有 cam 一起清); 同帧多次 Register 累加
        int f = Time.frameCount;
        if (f != _lastFrame)
        {
            foreach (var kv in _byCam) kv.Value.Clear();
            _lastFrame = f;
        }

        if (!_byCam.TryGetValue(cam, out var list))
            _byCam[cam] = list = new List<Item>(8);
        list.Add(new Item { mesh = mesh, matrix = matrix, mat = mat });
    }

    public static bool TryGet(Camera cam, out List<Item> items)
    {
        return _byCam.TryGetValue(cam, out items);
    }
}

// ══════════════════════════════════════════════════════════════════
// 相机跟随的"无限海面" 渲染:
//   每帧根据当前相机位置, 在相机前方指定距离 (forwards) 放置一组 tile mesh, 画到该相机上
//   Tile 中心的 XZ 会量化到 quantizeValue 网格, 保证多 tile 之间边缘不错位 (量化必须用 Mathf.Floor,
//   而不是 (int) 截断, 否则相机跨过 X/Z=0 时 tile 会跳变)
//
// 两条提交路径:
//   ① Graphics.DrawMesh(cam)   → 主 cam Forward Pass, 走自然视锥剔除, 看不见就不画 (省)
//   ② OceanMeshRegistry.Register → UnderWaterPostPass 里 cmd.DrawMesh 手绘 WaterMask Pass, 无剔除保底
// ══════════════════════════════════════════════════════════════════
[ExecuteAlways]
public class DrawOceanMesh : MonoBehaviour
{
    [Header("Tile Mesh 列表")]
    public Mesh[]   meshes;

    [Header("水面材质 (需含 WaterMask Pass)")]
    public Material oceanMat;

    // 水面通常不需要接收阴影 - 关掉能省一批 shader 变体 + 避免 shadowmap 采样
    // 项目如果确实需要阴影投射在水面 (河/湖), 再打开
    [Header("接收阴影")]
    public bool     receiveShadows = false;

    // ==== 常量 (相机偏移 / 量化步长 / 水面高度) ====
    private const float k_Forwards      = 10f;
    private const float k_QuantizeValue = 6.25f;   // 通常 = tile 尺寸的一半, 保证 tile 边缘对齐
    private const float k_YOffset       = -0.25f;

    // ==== 缓存 (避免每帧走 native 属性 getter) ====
    private Transform _tr;

    private void OnEnable()
    {
        _tr = transform;
        RenderPipelineManager.beginCameraRendering += BeginCameraRendering;
    }

    private void OnDisable()
    {
        RenderPipelineManager.beginCameraRendering -= BeginCameraRendering;
    }

    private void BeginCameraRendering(ScriptableRenderContext src, Camera cam)
    {
        // 只在真正的 Game / Scene 相机里画
        //   排除: Preview (材质球预览) / Reflection (反射探针, 水面出现在反射里没意义) / VR 二次相机 等
        if (cam.cameraType != CameraType.Game && cam.cameraType != CameraType.SceneView) return;
        if (meshes == null || oceanMat == null) return;

        var camTr  = cam.transform;

        // 相机前方投影点 - 等价 cam.transform.TransformPoint(Vector3.forward * forwards), 但避开完整 4x4 变换
        var newPos = camTr.position + camTr.forward * k_Forwards;
        newPos.y   = k_YOffset;

        // 用 Mathf.Floor 而非 (int) - (int) 是 "向 0 截断", 负数会导致 tile 跳变一格
        newPos.x = Mathf.Floor(newPos.x / k_QuantizeValue) * k_QuantizeValue;
        newPos.z = Mathf.Floor(newPos.z / k_QuantizeValue) * k_QuantizeValue;

        var matrix = Matrix4x4.TRS(newPos + _tr.position, Quaternion.identity, _tr.localScale);
        int layer  = gameObject.layer;

        for (int i = 0; i < meshes.Length; i++)
        {
            var mesh = meshes[i];
            if (mesh == null) continue;   // 美术拖拽时空槽保护

            // 路径 ①: 主 cam Forward Pass (自然视锥剔除, 远处 / 视野外自动省)
            Graphics.DrawMesh(
                mesh,
                matrix,
                oceanMat,
                layer,
                cam,
                submeshIndex : 0,
                properties   : null,
                castShadows  : ShadowCastingMode.Off,
                receiveShadows,
                probeAnchor        : null,
                lightProbeUsage    : LightProbeUsage.Off,
                lightProbeProxyVolume : null);

            // 路径 ②: WaterMask Pass 手绘 (cmd.DrawMesh, 无 CPU 剔除, 保底 RT 一定有内容)
            OceanMeshRegistry.Register(cam, mesh, matrix, oceanMat);
        }
    }
}
