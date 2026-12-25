using System;
using System.IO;
using System.Management;
using System.Security.Cryptography;
using System.Text;

namespace RMT
{
    class Device
    {
        public static string GetDeviceId(string projectDirectory = "")
        {
            string raw = "";
            try
            {
                raw = ReadHardwareValue("Win32_BaseBoard", "SerialNumber")
                    + ReadHardwareValue("Win32_Processor", "ProcessorId")
                    + ReadHardwareValue("Win32_DiskDrive", "SerialNumber");
            }
            catch { raw = ""; }

            if (!string.IsNullOrWhiteSpace(raw))
                return HashDeviceId(raw);

            // 仅使用主程序目录的 Cache，不写入用户目录等 RMT 以外的位置。
            string root = string.IsNullOrEmpty(projectDirectory) ? AppDomain.CurrentDomain.BaseDirectory : projectDirectory;
            return GetPersistentDeviceId(Path.Combine(root, "Cache"));
        }

        private static string HashDeviceId(string raw)
        {
            using (var sha = SHA256.Create())
            {
                byte[] bytes = sha.ComputeHash(Encoding.UTF8.GetBytes("RMT-ID-v1:" + raw));
                var sb = new StringBuilder(bytes.Length * 2);
                for (int i = 0; i < bytes.Length; i++)
                    sb.Append(bytes[i].ToString("x2"));
                return "HASH_" + sb.ToString();
            }
        }

        private static string ReadHardwareValue(string className, string propertyName)
        {
            using (var devices = new ManagementClass(className))
            using (var instances = devices.GetInstances())
                foreach (ManagementObject device in instances)
                {
                    using (device)
                    {
                        object value = device[propertyName];
                        return value == null ? "" : value.ToString();
                    }
                }
            return "";
        }

        internal static string GetPersistentDeviceId(string primaryDirectory, string backupDirectory)
        {
            // 两处都先读后建，避免首选目录恢复可写后生成新 UUID。
            string id = ReadPersistentDeviceId(primaryDirectory);
            if (id != "") return id;
            id = ReadPersistentDeviceId(backupDirectory);
            if (id != "") return id;
            id = GetPersistentDeviceId(primaryDirectory);
            return id != "" ? id : GetPersistentDeviceId(backupDirectory);
        }

        private static string ReadPersistentDeviceId(string directory)
        {
            try
            {
                if (string.IsNullOrEmpty(directory)) return "";
                string value = File.ReadAllText(Path.Combine(directory, "statistics-device-id"));
                Guid parsed;
                return Guid.TryParseExact(value, "N", out parsed) ? "RANDOM_" + parsed.ToString("N") : "";
            }
            catch { return ""; }
        }

        // 仅用于统计去重；两处均无法持久化时跳过上报。
        internal static string GetPersistentDeviceId(string directory)
        {
            try
            {
                Directory.CreateDirectory(directory);
                string path = Path.Combine(directory, "statistics-device-id");
                // 独占文件，避免多个实例同时生成不同标识。
                using (var file = new FileStream(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
                {
                    byte[] buffer = new byte[32];
                    Guid parsed;
                    if (file.Length == buffer.Length && file.Read(buffer, 0, buffer.Length) == buffer.Length
                        && Guid.TryParseExact(Encoding.ASCII.GetString(buffer), "N", out parsed))
                        return "RANDOM_" + parsed.ToString("N");

                    string value = Guid.NewGuid().ToString("N");
                    byte[] bytes = Encoding.ASCII.GetBytes(value);
                    file.Position = 0;
                    file.SetLength(0);
                    file.Write(bytes, 0, bytes.Length);
                    file.Flush();
                    return "RANDOM_" + value;
                }
            }
            catch
            {
                return "";
            }
        }
    }
}
