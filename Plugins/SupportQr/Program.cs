using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Text;
using ZXing;
using ZXing.Common;

internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        if (args.Length < 1)
            return 1;
        try
        {
            if (args.Length == 3 && args[0] == "--encode")
            {
                var text = File.ReadAllText(args[1], Encoding.UTF8);
                if (String.IsNullOrWhiteSpace(text))
                    return 2;
                var options = new EncodingOptions { Width = 640, Height = 640, Margin = 4 };
                options.Hints[EncodeHintType.CHARACTER_SET] = "UTF-8";
                var writer = new BarcodeWriter { Format = BarcodeFormat.QR_CODE, Options = options };
                using (var bitmap = writer.Write(text))
                    bitmap.Save(args[2], ImageFormat.Png);
                return 0;
            }
            bool toFile = args.Length == 3 && args[0] == "--decode";
            if (args.Length != 1 && !toFile)
                return 1;
            using (var bmp = new Bitmap(toFile ? args[1] : args[0]))
            {
                var reader = new BarcodeReader { AutoRotate = true };
                reader.Options.TryHarder = true;
                reader.Options.PossibleFormats = new[] { BarcodeFormat.QR_CODE };
                var result = reader.Decode(bmp);
                if (result == null || String.IsNullOrWhiteSpace(result.Text))
                    return 2;
                if (toFile)
                    File.WriteAllText(args[2], result.Text, new UTF8Encoding(false));
                else
                    Console.Out.Write(result.Text.Trim()); // 保留赞助页的原有调用协议。
                return 0;
            }
        }
        catch (Exception ex)
        {
            Console.Error.Write(ex.GetType().Name + ": " + ex.Message);
            return 3;
        }
    }
}
