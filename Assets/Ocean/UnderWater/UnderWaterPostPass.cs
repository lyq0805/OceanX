using UnityEngine;
using UnityEngine.Experimental.Rendering;
using UnityEngine.Rendering;
using UnityEngine.Rendering.Universal;

// 流程:
//   STEP 0) 算出 (a) 近平面 4 角世界坐标 (给 Post 用)
//                (b) 主相机视锥与 y=0 水平面的 XZ AABB (+ padding, 给俯视 RT 用)
//           俯视 RT 必须覆盖 "主相机能看到的水面 Mesh 实际世界位置", 不是近平面那一小块
//   STEP 1) 用俯视正交相机, 逐个 cmd.DrawMesh 手绘水面 (从 OceanMeshRegistry 读),
//           输出每个 (worldX, worldZ) 处的水面 worldY 到 _WaterMask_G
//           不走 context.Cull / DrawRenderers - 那条链会吃 Graphics.DrawMesh 的
//           主 cam 视锥前置剔除, 视角向下俯冲时水面被剔 → RT 空
//   STEP 2) 全屏后处理: vert 用 4 corners 双线性插值得到当前像素近裁切面的世界坐标,
//           用 nearPosWS.xz 采样 _WaterMask_G 取得该位置的水面高度,
//           与近平面 Y 比较 -> 决定 "相机镜头是否在水下" -> 在水下叠色
public class UnderWaterPostPass : ScriptableRenderPass
{
    private const string ProfilerTag = "UnderWaterPostPass";

    // Ocean_Array.shader 里 WaterMask 是 SubShader 第 0 个 Pass; 调整 shader Pass 顺序时同步这里
    private const int    k_WaterMaskPassIdx = 0;

    private readonly ProfilingSampler  m_ProfilingSampler;

    // PostPass 仅持有 "系统级" 全局变量 ID; Volume 参数 ID 已迁移到 UnderWaterVolume.SetGlobals 内部
    private static readonly int CamXZRectID      = Shader.PropertyToID("_CamXZRect");
    private static readonly int WaterMaskTexID   = Shader.PropertyToID("_WaterMask_G");
    private static readonly int FrustumCornersID = Shader.PropertyToID("_UW_FrustumCornersWS");

    // 俯视相机的 axis-swap 矩阵 (world.y ↔ view.z 交换, 让俯视 ortho 的深度轴对齐世界 Y)
    //   行意义: row0 = (1,0,0,0)  view.x = world.x
    //           row1 = (0,0,1,0)  view.y = world.z
    //           row2 = (0,1,0,0)  view.z = world.y
    //           row3 = (0,0,0,1)
    //   Matrix4x4 构造器吃的是"列", 所以下面 4 个 Vector4 是"上面 4 行的转置"
    private static readonly Matrix4x4 s_BasicAxis = new Matrix4x4(
        new Vector4(1, 0, 0, 0),   // col 0
        new Vector4(0, 0, 1, 0),   // col 1
        new Vector4(0, 1, 0, 0),   // col 2
        new Vector4(0, 0, 0, 1));  // col 3

    private RenderTargetHandle waterMaskRT;     // _WaterMask_G

    private Material           postMat;
    private UnderWaterVolume   _volume;

    // —— 俯视覆盖范围 (基于近平面 4 角 XZ + padding 向外扩) ——
    private Vector3 _nearCenter;   // 俯视相机中心 (Y=0; 主要用 X/Z)
    private Vector2 _nearHalf;     // AABB 半边长 (X/Z)

    // 复用避免每帧 GC
    private readonly Vector4[] _frustumCornersWS = new Vector4[4];

    public UnderWaterPostPass(RenderPassEvent renderPassEvent)
    {
        this.renderPassEvent = renderPassEvent;
        waterMaskRT.Init("_WaterMask_G");
        m_ProfilingSampler = new ProfilingSampler(ProfilerTag);

        var postShader = Shader.Find("Hidden/UnderWater/WaterPost");
        if (postShader != null) postMat = new Material(postShader);
    }

    public void SetVolume(UnderWaterVolume volume) => _volume = volume;

    public override void OnCameraSetup(CommandBuffer cmd, ref RenderingData renderingData)
    {
        // 早退: Volume 未注入 (理论上 RendererFeature 已过滤) 或 post shader 加载失败时跳过, 避免后续空引用
        if (_volume == null || postMat == null) return;

        // 分辨率由 Volume 提供 (_256/_512/_1024/_2048/_4096)
        int targetSize = (int)_volume.MaskResolution.value;
        cmd.GetTemporaryRT(waterMaskRT.id, targetSize, targetSize, 0, FilterMode.Bilinear, GraphicsFormat.R16_UNorm);
        ConfigureTarget(waterMaskRT.id);
        ConfigureColorStoreAction(RenderBufferStoreAction.DontCare);
        ConfigureDepthStoreAction(RenderBufferStoreAction.DontCare);
        ConfigureClear(ClearFlag.All, Color.black);
    }

    public override void Execute(ScriptableRenderContext context, ref RenderingData renderingData)
    {
        // 早退: 与 OnCameraSetup 对齐; 确保进入下面流程时 _volume 和 postMat 一定可用, 内部省去重复 null 判断
        if (_volume == null || postMat == null) return;

        CommandBuffer cmd = CommandBufferPool.Get();
        using (new ProfilingScope(cmd, m_ProfilingSampler))
        {
            CameraData cameraData = renderingData.cameraData;
            Camera camera = cameraData.camera;

            // ============= STEP 0a: 近平面 4 角 (给 STEP 2 Post Shader 用) =============
            float n = camera.nearClipPlane;
            _frustumCornersWS[0] = camera.ViewportToWorldPoint(new Vector3(0f, 0f, n)); // BL
            _frustumCornersWS[1] = camera.ViewportToWorldPoint(new Vector3(1f, 0f, n)); // BR
            _frustumCornersWS[2] = camera.ViewportToWorldPoint(new Vector3(0f, 1f, n)); // TL
            _frustumCornersWS[3] = camera.ViewportToWorldPoint(new Vector3(1f, 1f, n)); // TR

            // ============= STEP 0b: 用 4 corners 的 XZ min/max ± padding 作为俯视覆盖范围 =============
            // padding 必须 ≥ 主相机视见水面的最远距离, 否则远处水面 Mesh 会落在 RT 之外
            float padding = _volume.Padding.value;
            float minX = Mathf.Min(Mathf.Min(_frustumCornersWS[0].x, _frustumCornersWS[1].x),
                                   Mathf.Min(_frustumCornersWS[2].x, _frustumCornersWS[3].x)) - padding;
            float maxX = Mathf.Max(Mathf.Max(_frustumCornersWS[0].x, _frustumCornersWS[1].x),
                                   Mathf.Max(_frustumCornersWS[2].x, _frustumCornersWS[3].x)) + padding;
            float minZ = Mathf.Min(Mathf.Min(_frustumCornersWS[0].z, _frustumCornersWS[1].z),
                                   Mathf.Min(_frustumCornersWS[2].z, _frustumCornersWS[3].z)) - padding;
            float maxZ = Mathf.Max(Mathf.Max(_frustumCornersWS[0].z, _frustumCornersWS[1].z),
                                   Mathf.Max(_frustumCornersWS[2].z, _frustumCornersWS[3].z)) + padding;

            _nearCenter.x = (minX + maxX) * 0.5f;
            _nearCenter.y = 0f;
            _nearCenter.z = (minZ + maxZ) * 0.5f;
            _nearHalf.x   = (maxX - minX) * 0.5f;
            _nearHalf.y   = (maxZ - minZ) * 0.5f;

            // ============= STEP 1: 俯视渲染水面 -> _WaterMask_G =============
            Matrix4x4 translate = Matrix4x4.identity;
            translate.SetColumn(3, new Vector4(-_nearCenter.x, -100, -_nearCenter.z, 1));

            Matrix4x4 view    = s_BasicAxis * translate;
            Matrix4x4 rawProj = Matrix4x4.Ortho(-_nearHalf.x, _nearHalf.x,
                                                -_nearHalf.y, _nearHalf.y, -100, 1000);
            Matrix4x4 gpuProj = GL.GetGPUProjectionMatrix(rawProj, true);

            RenderingUtils.SetViewAndProjectionMatrices(cmd, view, gpuProj, false);
            cmd.SetGlobalTexture(WaterMaskTexID, waterMaskRT.id);
            // (minX, minZ, sizeX, sizeZ) - 给 Shader 把 worldPos.xz 映射到 RT 的 UV
            cmd.SetGlobalVector(CamXZRectID,
                new Vector4(_nearCenter.x - _nearHalf.x,
                            _nearCenter.z - _nearHalf.y,
                            _nearHalf.x * 2,
                            _nearHalf.y * 2));

            // ========== cmd.DrawMesh 手绘水面 (跳过 context.Cull) ==========
            // 走 OceanMeshRegistry: DrawOceanMesh 每帧 BeginCameraRendering 时已把 (mesh, matrix, mat) 塞了进来
            // 直接 cmd.DrawMesh 无 CPU 剔除, GPU 硬件裁剪兜底; 30 mesh 量级下 draw call 开销可忽略
            if (OceanMeshRegistry.TryGet(camera, out var oceanItems) && oceanItems.Count > 0)
            {
                for (int i = 0; i < oceanItems.Count; i++)
                {
                    var item = oceanItems[i];
                    cmd.DrawMesh(item.mesh, item.matrix, item.mat, 0, k_WaterMaskPassIdx);
                }
            }

            // 还原相机原始 VP
            RenderingUtils.SetViewAndProjectionMatrices(cmd, cameraData.GetViewMatrix(),
                                                            cameraData.GetGPUProjectionMatrix(), false);

            // ============= STEP 2: 后处理 -> 写到 cameraColorTarget =============
            cmd.SetGlobalVectorArray(FrustumCornersID, _frustumCornersWS);

            // Volume 参数批量注入 (打包为 Vector4 减少 cbuffer 占用 + SetGlobal 调用次数)
            _volume.SetGlobals(cmd);

            // 利用 URP 内置 swap 机制: source=cameraColorTarget, target=frontBuffer, 跑完 Blit 后 swap
            Blit(cmd, ref renderingData, postMat, 0);
        }
        context.ExecuteCommandBuffer(cmd);
        cmd.Clear();
        CommandBufferPool.Release(cmd);
    }

    public override void OnCameraCleanup(CommandBuffer cmd)
    {
        // 注: 即便 OnCameraSetup 因早退而未申请 RT, ReleaseTemporaryRT 对未申请 id 也是安全的 (no-op)
        cmd.ReleaseTemporaryRT(waterMaskRT.id);
    }
}
