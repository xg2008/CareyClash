using System;
using System.Runtime.InteropServices;
using Windows.Graphics.Effects;
using Windows.UI.Composition;

namespace CareyClash.App
{
    // Native Direct2D effect description used by the Windows compositor. No Win2D runtime required.
    [ComVisible(true), Guid("2FC57384-A068-44D7-A331-30982FCF7177"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IGraphicsEffectD2D1Interop
    {
        void GetEffectId(out Guid id);
        void GetNamedPropertyMapping([MarshalAs(UnmanagedType.LPWStr)] string name, out uint index, out uint mapping);
        uint GetPropertyCount();
        IntPtr GetProperty(uint index);
        [return: MarshalAs(UnmanagedType.Interface)] IGraphicsEffectSource GetSource(uint index);
        uint GetSourceCount();
    }

    [ComVisible(true), ClassInterface(ClassInterfaceType.None)]
    public sealed class GlassBlur : IGraphicsEffect, IGraphicsEffectD2D1Interop
    {
        public string Name { get; set; }
        private readonly IGraphicsEffectSource source = new CompositionEffectSourceParameter("Backdrop");
        private readonly float sigma;
        public GlassBlur(float amount) { Name = "GlassBlur"; sigma = amount; }
        public void GetEffectId(out Guid id) { id = new Guid("1FEB6D69-2FE6-4AC9-8C58-1D7F93E7A6A5"); }
        public void GetNamedPropertyMapping(string name, out uint index, out uint mapping)
        {
            index = 0; mapping = 1;
            if (name != "StandardDeviation") throw new ArgumentException();
        }
        public uint GetPropertyCount() { return 3; }
        public IntPtr GetProperty(uint index)
        {
            if (index == 0) return Box(sigma);
            if (index == 1 || index == 2) return Box((uint)1); // balanced, hard edges
            throw new ArgumentException();
        }
        public IGraphicsEffectSource GetSource(uint index) { if (index != 0) throw new ArgumentException(); return source; }
        private static IntPtr Box(object v)
        {
            var id = typeof(IPropertyValueStatics).GUID;
            IPropertyValueStatics factory;
            RoGetActivationFactory("Windows.Foundation.PropertyValue", ref id, out factory);
            return v is float ? factory.CreateSingle((float)v) : factory.CreateUInt32((uint)v);
        }

        [DllImport("combase.dll", PreserveSig=false)]
        private static extern void RoGetActivationFactory([MarshalAs(UnmanagedType.HString)] string name, ref Guid iid, out IPropertyValueStatics factory);

        [ComImport, Guid("629BDBC8-D932-4FF4-96B9-8D96C5C1E858"), InterfaceType(ComInterfaceType.InterfaceIsIInspectable)]
        private interface IPropertyValueStatics
        {
            void CreateEmpty();
            void CreateUInt8();
            void CreateInt16();
            void CreateUInt16();
            void CreateInt32();
            IntPtr CreateUInt32(uint value);
            void CreateInt64();
            void CreateUInt64();
            IntPtr CreateSingle(float value);
        }
        public uint GetSourceCount() { return 1; }
    }
}
