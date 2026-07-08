using System;
using System.Collections;
using System.Collections.Generic;
using UnityEngine;

// ══════════════════════════════════════════════════════════════════
// OceanForceMgr
//   基于 ComputeShader 计算物体在海面下的浮力 / 阻尼, 通过 Rigidbody.AddForceAtPosition 施加
//   与 DrawOceanMesh (水面渲染) 解耦: 前者只关心物理, 后者只关心渲染
//
// 参数一致性注意:
//   dispTexture2DArray / frameRate / waveScale / dispPow 这 4 个参数
//   必须与 DrawOceanMesh 上的同名参数保持一致, 否则 GPU 计算的浮力位置与水面渲染位置不同步
//   (未来可考虑抽成 ScriptableObject 单一数据源, 双端引用)
// ══════════════════════════════════════════════════════════════════
public class OceanForceMgr : MonoBehaviour
{
    public Texture2DArray dispTexture2DArray;  // Texture2DArray 对象
    public ComputeShader OceanForceCS;
    public float frameRate = 24.0f;
    public float waveScale = 60.0f;
    public float dispPow = 2.0f;
    public Transform[] targets;
    public Rigidbody rigidbody;

    public float density;
    public float gravity;
    public float sampleVolume;
    public float objectMass = 1.0f;
    public float waterDrag = 0.5f; //阻尼

    private ComputeBuffer posBuffer;
    private ComputeBuffer outputBuffer;

    private int width = 256;
    private int height = 256;

    private List<Vector3> positions = new List<Vector3>();
    private Vector3[] result;
    private int kernelID;

    private bool init;

    void Start()
    {
        if(targets.Length<1 || !OceanForceCS || !dispTexture2DArray)
            return;

        init = true;

        posBuffer = new ComputeBuffer(targets.Length, sizeof(float) * 3);
        outputBuffer = new ComputeBuffer(targets.Length, sizeof(float) * 3);
        
        // positions.Clear();
        // foreach (var target in targets)
        // {
        //     positions.Add(target.position);
        // }
        // posBuffer.SetData(positions.ToArray());
        
        // 获取 kernel ID
        kernelID = OceanForceCS.FindKernel("CSMain");
        
        // 绑定资源
        OceanForceCS.SetTexture(kernelID, "_DispTexArray", dispTexture2DArray);
        OceanForceCS.SetBuffer(kernelID, "_ObjectPositions", posBuffer);
        OceanForceCS.SetBuffer(kernelID, "_OutputForces", outputBuffer);
    }

    private Vector3 _tempForce = new Vector3();
    private Vector3[] _resultForce;
    private void FixedUpdate()
    {
        if(!init)
            return;

        int objectCount = targets.Length;
        
        positions.Clear();
        foreach (var target in targets)
        {
            positions.Add(target.position);
        }
        posBuffer.SetData(positions);
        
        OceanForceCS.SetInt("_ObjectCount",objectCount);
        OceanForceCS.SetFloat("_Time", Time.timeSinceLevelLoad);
        OceanForceCS.SetFloat("_FrameRate", frameRate);
        OceanForceCS.SetInt("_FrameCount", dispTexture2DArray.depth);
        OceanForceCS.SetFloat("_PosUVScale", waveScale);
        OceanForceCS.SetFloat("_DispPow", dispPow);
        OceanForceCS.SetFloat("_Density", density);
        OceanForceCS.SetFloat("_Gravity", gravity);
        OceanForceCS.SetFloat("_SampleVolume", sampleVolume);

        // 执行 ComputeShader
        int threadGroups = targets.Length;
        OceanForceCS.Dispatch(kernelID, threadGroups, 1, 1);

        if (_resultForce == null || _resultForce.Length != objectCount)
        {
            _resultForce = new Vector3[objectCount];
        }
        
        outputBuffer.GetData(_resultForce);

        float deltaTime = Time.fixedDeltaTime;
        for (int i = 0; i < objectCount; i++)
        {
            _tempForce.Set(0,-gravity * objectMass,0); //重力
            Vector3 force = _resultForce[i] + _tempForce; //计算合力
            //targets[i].position += (force / objectMass) * deltaTime; //计算偏移 F/M * t
            rigidbody.AddForceAtPosition(force / objectMass * deltaTime,targets[i].position,ForceMode.Force);
        }
    }

    private void OnDestroy()
    {
        if(posBuffer != null)
            posBuffer.Release();
    }
}
