using System.Numerics;
using Sdcb.SimdPaddleOCR;
using Sdcb.SimdPaddleOCR.Models.ChineseV6Tiny;

namespace SimdPaddleOcrBridge;

/// <summary>
/// SimdPaddleOCR (PP-OCRv6 tiny) 托管封装。net10.0，无原生依赖。
/// 供 RMT C# 侧直接使用；当前未接入主程序。
/// </summary>
public sealed class OcrBridge : IDisposable
{
    private readonly PaddleOcrAll _ocr;

    public OcrBridge(int detThreads = 4, int lineWorkers = 4)
    {
        var options = new PaddleOcrOptions
        {
            DetIntraOpThreads = detThreads,
            LineWorkerCount = lineWorkers,
        };
        _ocr = PaddleOcrAll.Load(ChineseV6TinyModels.Default, options);
    }

    /// <summary>识别交错像素。format 默认 Bgr24。</summary>
    public OcrOutput Recognize(ReadOnlySpan<byte> pixels, int width, int height, int stride,
        ImagePixelFormat format = ImagePixelFormat.Bgr24)
    {
        PaddleOcrResult r = _ocr.Run(pixels, width, height, stride, format);
        return ToOutput(r);
    }

    public static OcrOutput ToOutput(PaddleOcrResult r) => new()
    {
        Text = r.Text,
        DetectedCount = r.DetectedCount,
        Lines = r.Lines.Select(l => new OcrLine
        {
            Text = l.Text,
            Score = l.RecognitionScore,
            Box = new OcrBox
            {
                X1 = l.Box.X1, Y1 = l.Box.Y1,
                X2 = l.Box.X2, Y2 = l.Box.Y2,
                X3 = l.Box.X3, Y3 = l.Box.Y3,
                X4 = l.Box.X4, Y4 = l.Box.Y4,
                Score = l.Box.Score,
            },
        }).ToArray(),
    };

    public void Dispose() => _ocr.Dispose();
}

public sealed class OcrOutput
{
    public required string Text { get; init; }
    public int DetectedCount { get; init; }
    public required OcrLine[] Lines { get; init; }
}

public sealed class OcrLine
{
    public required string Text { get; init; }
    public float Score { get; init; }
    public required OcrBox Box { get; init; }
}

public sealed class OcrBox
{
    public float X1 { get; init; }
    public float Y1 { get; init; }
    public float X2 { get; init; }
    public float Y2 { get; init; }
    public float X3 { get; init; }
    public float Y3 { get; init; }
    public float X4 { get; init; }
    public float Y4 { get; init; }
    public float Score { get; init; }
}
