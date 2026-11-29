// Small offline GLB preview host. Uses .NET Framework / WPF already required by RMT.
// VRM expressions and secondary joints are evaluated in the offline viewer.
using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.IO;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Media.Media3D;
using System.Windows.Threading;
using System.Web.Script.Serialization;

static class Program {
    [StructLayout(LayoutKind.Sequential)]
    struct CursorPoint { public int X, Y; }

    [DllImport("user32.dll")]
    static extern bool GetCursorPos(out CursorPoint point);

    [STAThread]
    static int Main(string[] args) {
        try {
            int parentPid, initialYaw = 0;
            bool inspect = (args.Length == 2 || args.Length == 3) && args[1] == "--inspect";
            bool walk = args.Length == 2 && args[1] == "--walk-left";
            if (walk) initialYaw = -90;
            if ((args.Length != 1 && !inspect && !walk) || !Int32.TryParse(args[0], out parentPid)) return 2;
            bool poseInspection = inspect && args.Length == 3;
            if (poseInspection && !Int32.TryParse(args[2], NumberStyles.Integer, CultureInfo.InvariantCulture, out initialYaw))
                return 2;
            Process parent = Process.GetProcessById(parentPid);
            var loader = new Glb(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "RuoMengTu.glb"));
            var model = loader.Load(walk);
            var bounds = model.Bounds;
            double height = bounds.SizeY;
            if (height <= 0) throw new InvalidDataException("Empty model");
            var center = new Point3D(bounds.X + bounds.SizeX / 2, bounds.Y + height / 2, bounds.Z + bounds.SizeZ / 2);
            var view = new Viewport3D { IsHitTestVisible = false };
            var camera = new OrthographicCamera(new Point3D(center.X, center.Y, center.Z + 4),
                new Vector3D(0, 0, -1), new Vector3D(0, 1, 0), height);
            // Closely spaced strands and seam layers share the native depth buffer.
            double reach = Math.Sqrt(bounds.SizeX * bounds.SizeX + bounds.SizeZ * bounds.SizeZ) * .5 + .25;
            camera.NearPlaneDistance = Math.Max(.01, 4 - reach);
            camera.FarPlaneDistance = 4 + reach;
            view.Camera = camera;
            // White ambient light preserves the original paint on unlit materials.
            var lights = new Model3DGroup();
            lights.Children.Add(new AmbientLight(Colors.White));
            lights.Children.Add(new DirectionalLight(Color.FromRgb(65, 65, 65), new Vector3D(-1, -1, -2)));
            view.Children.Add(new ModelVisual3D { Content = lights });
            view.Children.Add(new ModelVisual3D { Content = model });
            view.ClipToBounds = true;
            var root = new Grid { Background = Brushes.Transparent };
            root.Children.Add(view);
            var window = new Window {
                Title = "RMT 3D Loading", Width = 440,
                Height = Math.Max(320, Math.Min(720, SystemParameters.WorkArea.Height - 32)),
                WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize,
                AllowsTransparency = true, Background = Brushes.Transparent,
                // Inspection mode exposes the otherwise taskbar-free window
                // to desktop acceptance tools; rendering is exactly the same.
                ShowInTaskbar = inspect || walk, Topmost = true, Content = root
            };

            window.SizeChanged += delegate {
                if (window.ActualHeight > 0)
                    camera.Width = height * 1.06 * window.ActualWidth / window.ActualHeight;
            };
            window.Left = SystemParameters.WorkArea.Right - window.Width - 24;
            window.Top = SystemParameters.WorkArea.Bottom - window.Height;

            var close = new Button { Content = "×", Width = 26, Height = 26,
                HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
                ToolTip = "关闭 / Close", Margin = new Thickness(0, 4, 4, 0) };
            close.Click += delegate { window.Close(); };
            root.Children.Add(close);
            root.MouseLeftButtonDown += delegate(object sender, MouseButtonEventArgs e) {
                if (!close.IsMouseOver) window.DragMove();
            };
            var turntable = new AxisAngleRotation3D(new Vector3D(0, 1, 0), initialYaw % 360);
            model.Transform = new RotateTransform3D(turntable, center);
            loader.SortTransparent(turntable.Angle);
            root.MouseWheel += delegate(object sender, MouseWheelEventArgs e) {
                turntable.Angle = (turntable.Angle + Math.Sign(e.Delta) * 10) % 360;
                loader.SortTransparent(turntable.Angle);
            };
            // Screen coordinates work even when another application owns focus.
            var gaze = new DispatcherTimer(DispatcherPriority.Background);
            var motionClock = Stopwatch.StartNew();
            var activeInterval = TimeSpan.FromMilliseconds(25);
            var idleInterval = TimeSpan.FromMilliseconds(100);
            double lastTick = 0, smileStarted = -2, currentYaw = 0, currentPitch = 0;
            root.MouseRightButtonUp += delegate {
                smileStarted = motionClock.Elapsed.TotalSeconds;
                gaze.Interval = activeInterval;
            };
            gaze.Interval = walk ? TimeSpan.FromMilliseconds(33) : activeInterval;
            gaze.Tick += delegate {
                if (walk) {
                    loader.Walk(motionClock.Elapsed.TotalSeconds);
                    return;
                }
                CursorPoint cursor;
                if (!window.IsVisible || !window.IsLoaded || !GetCursorPos(out cursor)) return;
                Point local = window.PointFromScreen(new Point(cursor.X, cursor.Y));
                double horizontal = Math.Tanh((local.X - window.ActualWidth * .5) / 420);
                double vertical = Math.Tanh((local.Y - window.ActualHeight * .23) / 340);
                double facing = Math.Cos(turntable.Angle * Math.PI / 180);
                double now = motionClock.Elapsed.TotalSeconds;
                double phase = now % 4.3;
                double dt = Math.Min(.14, now - lastTick);
                double follow = 1 - Math.Exp(-dt / .085);
                double targetYaw = horizontal * 15 * facing, targetPitch = vertical * 8;
                currentYaw += (targetYaw - currentYaw) * follow;
                currentPitch += (targetPitch - currentPitch) * follow;
                bool turning = loader.SetGaze(Math.Round(currentYaw, 1), Math.Round(currentPitch, 1));
                double smileAge = now - smileStarted;
                double smile = Math.Max(0, Math.Min(1, Math.Min(smileAge / .15, (1.2 - smileAge) / .32)));
                bool moving = loader.Animate(dt, Math.Max(0, 1 - Math.Abs(phase - .15) / .15),
                    .82 * smile * smile * (3 - 2 * smile));
                lastTick = now;
                var interval = turning || moving || phase < .4 ? activeInterval : idleInterval;
                if (gaze.Interval != interval) gaze.Interval = interval;
            };
            window.ContentRendered += delegate {
                window.Title = "RMT 3D Mascot";
                if (!poseInspection) gaze.Start();
            };
            var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
            timer.Tick += delegate { if (parent.HasExited) window.Close(); };
            window.Closed += delegate { gaze.Stop(); timer.Stop(); parent.Dispose(); };
            timer.Start();
            new Application().Run(window);
            return 0;
        } catch (Exception e) {
            // No modal error dialog: the parent detects startup failure and resets its toggle.
            Trace.WriteLine(e);
            return 1;
        }
    }
}

sealed partial class Glb {
    Dictionary<string, object> doc;
    byte[] bin;
    readonly AxisAngleRotation3D headYaw = new AxisAngleRotation3D(new Vector3D(0, 1, 0), 0);
    readonly AxisAngleRotation3D headPitch = new AxisAngleRotation3D(new Vector3D(1, 0, 0), 0);
    bool hasHead;
    public bool SetGaze(double yaw, double pitch) {
        if (!hasHead || (yaw == headYaw.Angle && pitch == headPitch.Angle)) return false;
        springsAwake = true;
        headYaw.Angle = yaw;
        headPitch.Angle = pitch;
        return true;
    }
    readonly Dictionary<int, Material> materials = new Dictionary<int, Material>();
    static Dictionary<string, object> Obj(object value) { return (Dictionary<string, object>)value; }
    static object[] Arr(object value) {
        var list = value as ArrayList;
        return list != null ? list.ToArray() : (object[])value;
    }
    static int Num(object value) { return Convert.ToInt32(value); }
    static double Real(object value) { return Convert.ToDouble(value); }
    Dictionary<string, object> Item(string key, int index) { return Obj(Arr(doc[key])[index]); }

    public Glb(string path) {
        using (var reader = new BinaryReader(File.OpenRead(path))) {
            if (reader.ReadUInt32() != 0x46546c67 || reader.ReadUInt32() != 2) throw new InvalidDataException("GLB header");
            if (reader.ReadUInt32() != reader.BaseStream.Length) throw new InvalidDataException("GLB size");
            int count = reader.ReadInt32();
            if (reader.ReadUInt32() != 0x4e4f534a) throw new InvalidDataException("GLB JSON");
            var json = new JavaScriptSerializer { MaxJsonLength = 64 * 1024 * 1024 };
            doc = json.Deserialize<Dictionary<string, object>>(System.Text.Encoding.UTF8.GetString(reader.ReadBytes(count)));
            count = reader.ReadInt32();
            if (reader.ReadUInt32() != 0x004e4942) throw new InvalidDataException("GLB BIN");
            bin = reader.ReadBytes(count);
            if (bin.Length != count) throw new InvalidDataException("Truncated GLB");
        }
    }

    // Accessors are interleaved or tightly packed little-endian data in the GLB buffer.
    static int ComponentSize(int type) {
        switch (type) {
            case 5120: case 5121: return 1;
            case 5122: case 5123: return 2;
            case 5125: case 5126: return 4;
            default: throw new InvalidDataException("Unsupported glTF component");
        }
    }

    double Component(int type, int offset, bool normalized) {
        switch (type) {
            case 5120:
                int signedByte = unchecked((sbyte)bin[offset]);
                return normalized ? Math.Max(-1, signedByte / 127.0) : signedByte;
            case 5121: return normalized ? bin[offset] / 255.0 : bin[offset];
            case 5122:
                short signed = BitConverter.ToInt16(bin, offset);
                return normalized ? Math.Max(-1, signed / 32767.0) : signed;
            case 5123:
                ushort value = BitConverter.ToUInt16(bin, offset);
                return normalized ? value / 65535.0 : value;
            case 5125: return BitConverter.ToUInt32(bin, offset);
            case 5126: return BitConverter.ToSingle(bin, offset);
            default: throw new InvalidDataException("Unsupported glTF component");
        }
    }

    double[] Access(int index, int width) {
        var accessor = Item("accessors", index);
        string expected = width == 1 ? "SCALAR" : "VEC" + width;
        if ((string)accessor["type"] != expected) throw new InvalidDataException("Unexpected accessor width");
        int type = Num(accessor["componentType"]), size = ComponentSize(type);
        int count = Num(accessor["count"]);
        bool normalized = accessor.ContainsKey("normalized") && (bool)accessor["normalized"];
        var values = new double[checked(count * width)];
        if (accessor.ContainsKey("bufferView")) {
            var view = Item("bufferViews", Num(accessor["bufferView"]));
            int offset = Offset(accessor);
            int stride = view.ContainsKey("byteStride") ? Num(view["byteStride"]) : size * width;
            for (int i = 0; i < count; i++) {
                for (int j = 0; j < width; j++)
                    values[i * width + j] = Component(type, checked(offset + i * stride + j * size), normalized);
            }
        }
        if (accessor.ContainsKey("sparse")) {
            var sparse = Obj(accessor["sparse"]);
            var indices = Obj(sparse["indices"]);
            int kind = Num(indices["componentType"]), indexOffset = Offset(indices);
            int valueOffset = Offset(Obj(sparse["values"]));
            for (int i = 0; i < Num(sparse["count"]); i++) {
                int vertex = checked((int)Component(kind, indexOffset + i * ComponentSize(kind), false));
                for (int j = 0; j < width; j++)
                    values[vertex * width + j] = Component(type, valueOffset + (i * width + j) * size, normalized);
            }
        }
        return values;
    }

    int Offset(Dictionary<string,object> accessor) {
        var view=Item("bufferViews",Num(accessor["bufferView"]));
        return (view.ContainsKey("byteOffset")?Num(view["byteOffset"]):0)+(accessor.ContainsKey("byteOffset")?Num(accessor["byteOffset"]):0);
    }
    Material MaterialAt(int index) {
        Material cached;
        if (materials.TryGetValue(index, out cached)) return cached;
        var m = Item("materials", index);
        var pbr = Obj(m["pbrMetallicRoughness"]);
        Brush brush;
        if (pbr.ContainsKey("baseColorTexture")) {
            var texture = Item("textures", Num(Obj(pbr["baseColorTexture"])["index"]));
            var img = Item("images", Num(texture["source"]));
            var buffer = Item("bufferViews", Num(img["bufferView"]));
            int offset = buffer.ContainsKey("byteOffset") ? Num(buffer["byteOffset"]) : 0;
            using (var stream = new BufferedStream(new MemoryStream(bin, offset, Num(buffer["byteLength"]), false))) {
                var bitmap = new BitmapImage();
                bitmap.BeginInit(); bitmap.CacheOption = BitmapCacheOption.OnLoad;
                bitmap.StreamSource = stream; bitmap.EndInit(); bitmap.Freeze();
                bool opaque = !m.ContainsKey("alphaMode") || (string)m["alphaMode"] == "OPAQUE";
                BitmapSource painted = opaque ? (BitmapSource)new FormatConvertedBitmap(bitmap, PixelFormats.Bgr32, null, 0) : bitmap;
                if (pbr.ContainsKey("baseColorFactor") || (m.ContainsKey("alphaMode") && (string)m["alphaMode"] == "MASK")) {
                    var factor = pbr.ContainsKey("baseColorFactor") ? Arr(pbr["baseColorFactor"]) : new object[] { 1, 1, 1, 1 };
                    var source = new FormatConvertedBitmap(bitmap, PixelFormats.Bgra32, null, 0);
                    int stride = source.PixelWidth * 4;
                    var pixels = new byte[stride * source.PixelHeight];
                    source.CopyPixels(pixels, stride, 0);
                    bool mask = m.ContainsKey("alphaMode") && (string)m["alphaMode"] == "MASK";
                    double cutoff = m.ContainsKey("alphaCutoff") ? Real(m["alphaCutoff"]) : 0.5;
                    // Four million texels can share the same 256-entry sRGB conversion.
                    var channels = new byte[3][];
                    for (int c = 0; c < 3; c++) {
                        channels[c] = new byte[256];
                        for (int i = 0; i < 256; i++) {
                            double value = i / 255.0;
                            double linear = value <= .04045 ? value / 12.92 : Math.Pow((value + .055) / 1.055, 2.4);
                            linear *= Real(factor[2 - c]);
                            value = linear <= .0031308 ? linear * 12.92 : 1.055 * Math.Pow(linear, 1 / 2.4) - .055;
                            channels[c][i] = (byte)Math.Max(0, Math.Min(255, Math.Round(value * 255)));
                        }
                    }
                    double opacity = Real(factor[3]);
                    for (int p = 0; p < pixels.Length; p += 4) {
                        for (int c = 0; c < 3; c++) pixels[p + c] = channels[c][pixels[p + c]];
                        double alpha = pixels[p + 3] / 255.0 * opacity;
                        pixels[p + 3] = opaque ? (byte)255 : mask ? (alpha >= cutoff ? (byte)255 : (byte)0) : (byte)Math.Round(alpha * 255);
                    }
                    painted = BitmapSource.Create(source.PixelWidth, source.PixelHeight, 96, 96, PixelFormats.Bgra32, null, pixels, stride);
                    painted.Freeze();
                }
                brush = new ImageBrush(painted) { TileMode = TileMode.Tile, ViewportUnits = BrushMappingMode.Absolute, Viewport = new Rect(0, 0, 1, 1) };
            }
        } else {
            var color = pbr.ContainsKey("baseColorFactor") ? Arr(pbr["baseColorFactor"]) : new object[] { 1, 1, 1, 1 };
            brush = new SolidColorBrush(Color.FromScRgb((float)Real(color[3]), (float)Real(color[0]), (float)Real(color[1]), (float)Real(color[2])));
        }
        brush.Freeze();
        bool unlit = m.ContainsKey("extensions") && Obj(m["extensions"]).ContainsKey("KHR_materials_unlit");
        // A single WPF pass avoids depth speckles between layered hair surfaces.
        var diffuse = new DiffuseMaterial(brush);
        diffuse.AmbientColor = unlit ? Colors.White : Color.FromRgb(205, 205, 205);
        diffuse.Color = unlit ? Colors.Black : Colors.White;
        cached = diffuse;
        cached.Freeze(); materials[index] = cached;
        return cached;
    }

    readonly List<GeometryModel3D> transparent = new List<GeometryModel3D>();
    Model3DGroup sceneGroup;
    int opaqueCount;
    // WPF writes depth for transparent textured polygons. Draw solid skin and
    // fabric first, then order cutout layers from the back of the character.
    public void SortTransparent(double yaw) {
        if (sceneGroup == null || transparent.Count == 0) return;
        double angle = yaw * Math.PI / 180;
        double sx = -Math.Sin(angle), sz = Math.Cos(angle);
        var ordered = new List<KeyValuePair<double, GeometryModel3D>>();
        foreach (var model in transparent) {
            Rect3D box = model.Bounds;
            double depth = (box.X + box.SizeX * .5) * sx + (box.Z + box.SizeZ * .5) * sz;
            int i = ordered.Count;
            while (i > 0 && ordered[i - 1].Key > depth) i--;
            ordered.Insert(i, new KeyValuePair<double, GeometryModel3D>(depth, model));
        }
        while (sceneGroup.Children.Count > opaqueCount) sceneGroup.Children.RemoveAt(sceneGroup.Children.Count - 1);
        foreach (var part in ordered) sceneGroup.Children.Add(part.Value);
    }

    public Model3DGroup Load(bool walk = false) {
        if (sceneGroup != null) return sceneGroup;
        InitPose(walk);
        var result = new Model3DGroup();
        int scene = doc.ContainsKey("scene") ? Num(doc["scene"]) : 0;
        foreach (var node in Arr(Item("scenes", scene)["nodes"]))
            AddNode(Num(node), Matrix3D.Identity, result);
        sceneGroup = result;
        opaqueCount = result.Children.Count;
        SortTransparent(0);
        materials.Clear();
        doc = null;
        bin = null;
        return result;
    }

    void AddNode(int index, Matrix3D parent, Model3DGroup result) {
        var node = Item("nodes", index);
        var local = NodeMatrix(node);
        local.Append(parent);
        if (node.ContainsKey("mesh")) {
            foreach (var value in Arr(Item("meshes", Num(node["mesh"]))["primitives"])) {
                var primitive = Obj(value);
                if (primitive.ContainsKey("mode") && Num(primitive["mode"]) != 4) throw new InvalidDataException("Triangles required");
                var attr = Obj(primitive["attributes"]);
                var positions = Access(Num(attr["POSITION"]), 3);
                var points = new Point3DCollection(positions.Length / 3);
                for (int i = 0; i < positions.Length; i += 3)
                    points.Add(new Point3D(positions[i], positions[i + 1], positions[i + 2]));
                points.Freeze();
                var mesh = new MeshGeometry3D { Positions = points };
                if (attr.ContainsKey("NORMAL")) {
                    var normals = Access(Num(attr["NORMAL"]), 3);
                    var vectors = new Vector3DCollection(normals.Length / 3);
                    for (int i = 0; i < normals.Length; i += 3)
                        vectors.Add(new Vector3D(normals[i], normals[i + 1], normals[i + 2]));
                    vectors.Freeze();
                    mesh.Normals = vectors;
                }
                if (attr.ContainsKey("TEXCOORD_0")) {
                    var uv = Access(Num(attr["TEXCOORD_0"]), 2);
                    var coords = new PointCollection(uv.Length / 2);
                    for (int i = 0; i < uv.Length; i += 2) coords.Add(new Point(uv[i], uv[i + 1]));
                    coords.Freeze();
                    mesh.TextureCoordinates = coords;
                }
                var triangles = new Int32Collection();
                if (primitive.ContainsKey("indices")) {
                    foreach (double indexValue in Access(Num(primitive["indices"]), 1))
                        triangles.Add(checked((int)indexValue));
                } else {
                    for (int i = 0; i < points.Count; i++) triangles.Add(i);
                }
                triangles.Freeze();
                mesh.TriangleIndices = triangles;
                BindPose(index, node, primitive, mesh);
                int materialIndex = Num(primitive["material"]);
                var material = MaterialAt(materialIndex);
                var model = new GeometryModel3D(mesh, material) { Transform = new MatrixTransform3D(local) };
                var materialDef = Item("materials", materialIndex);
                if (materialDef.ContainsKey("doubleSided") && (bool)materialDef["doubleSided"]) model.BackMaterial = material;
                string nodeName = node.ContainsKey("name") ? Convert.ToString(node["name"]) : "";
                if (nodeName == "RuoMengTu_Face" || nodeName == "RuoMengTu_HeadShell") {
                    var transform = new Transform3DGroup();
                    var neck = headPivot;
                    transform.Children.Add(model.Transform);
                    transform.Children.Add(new RotateTransform3D(headPitch, neck));
                    transform.Children.Add(new RotateTransform3D(headYaw, neck));
                    model.Transform = transform;
                    hasHead = true;
                }
                if (materialDef.ContainsKey("alphaMode") && (string)materialDef["alphaMode"] != "OPAQUE")
                    transparent.Add(model);
                else result.Children.Add(model);
            }
        }
        if (node.ContainsKey("children")) foreach (var child in Arr(node["children"])) AddNode(Num(child), local, result);
    }
}


