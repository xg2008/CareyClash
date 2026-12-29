using System;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Animation;
using CareyClash.Shared;

namespace CareyClash.App
{
    // Draw in a 340 x 132 DIP design space. The central 120 DIPs belong to the power orb.
    public sealed class CitySkylineControl : FrameworkElement
    {
        string region;
        readonly bool dark,glass;
        public CitySkylineControl(bool dark,bool glass)
        {
            this.dark=dark;this.glass=glass;
            IsHitTestVisible=false;ClipToBounds=true;Height=132;
            var fade=new LinearGradientBrush{StartPoint=new Point(.5,0),EndPoint=new Point(.5,1)};
            fade.GradientStops.Add(new GradientStop(Colors.Transparent,0));
            fade.GradientStops.Add(new GradientStop(Colors.Black,.24));
            fade.GradientStops.Add(new GradientStop(Colors.Black,.72));
            fade.GradientStops.Add(new GradientStop(Colors.Transparent,1));
            OpacityMask=fade;
        }
        public void ShowNode(string node,bool visible)
        {
            Visibility=visible?Visibility.Visible:Visibility.Collapsed;
            string next=SkylineRegion.FromNode(node);
            if(next==region)return;
            region=next;
            double strength=dark?.66:glass?.53:.45;
            Opacity=strength;
            BeginAnimation(OpacityProperty,new DoubleAnimation(0,strength,TimeSpan.FromMilliseconds(450)){FillBehavior=FillBehavior.Stop});
            InvalidateVisual();
        }
        static void Wheel(DrawingContext dc,Brush ink,double x,double y)
        {
            var pen=new Pen(ink,1.9);
            dc.DrawEllipse(null,pen,new Point(x,y),25,25);
            for(int i=0;i<16;i++){
                double a=i*Math.PI/8;
                var end=new Point(x+25*Math.Cos(a),y+25*Math.Sin(a));
                dc.DrawLine(new Pen(ink,.65),new Point(x,y),end);
                dc.DrawEllipse(ink,null,end,1.6,1.6);
            }
            dc.DrawLine(pen,new Point(x,y),new Point(x-10,109));
            dc.DrawLine(pen,new Point(x,y),new Point(x+10,109));
        }
        protected override void OnRender(DrawingContext dc)
        {
            if(ActualWidth<=0||ActualHeight<=0)return;
            dc.PushTransform(new ScaleTransform(ActualWidth/340,ActualHeight/132));
            string left="#4287BB",right="#37A9B2",path="";
            switch(region){
                case "SG":
                    left="#009778";right="#059DB6";
                    path="M18,108 L21,58 32,58 29,108 Z M42,108 L43,56 54,56 54,108 Z M66,108 L65,55 76,55 81,108 Z M10,51 Q46,48 88,42 Q85,55 71,55 L23,60 Q14,59 10,51 Z M259,108 Q260,77 244,69 Q262,64 278,69 Q263,78 264,108 Z";
                    break;
                case "JP":
                    left="#5356BA";right="#DF759A";
                    path="M18,108 Q46,83 48,41 L50,19 52,41 Q54,83 82,108 L70,108 Q50,75 30,108 Z M37,69 H63 V76 H37 Z M43,45 H57 V51 H43 Z M281,109 L287,52 282,44 283,40 287,40 289,14 291,40 295,40 296,44 291,52 297,109 Z";
                    break;
                case "HK":
                    left="#028DB1";right="#8656C6";
                    path="M22,108 V49 L41,29 V46 L55,60 V108 Z M26,22 H28 V48 H26 Z M37,15 H39 V36 H37 Z M66,108 V67 H85 V108 Z M277,108 V55 Q290,10 303,55 V108 Z M313,108 V71 H329 V108 Z";
                    break;
                case "TW":
                    left="#DC9420";right="#079A94";
                    path="M42,108 L46,92 H43 L39,79 H43 L39,66 H43 L39,53 H43 L39,40 H45 V32 H50 V14 H52 V32 H57 V40 H63 L59,53 H63 L59,66 H63 L59,79 H63 L59,92 H56 L60,108 Z M287,108 V67 L305,56 V108 Z";break;
                case "US":
                    left="#296BD7";right="#DC8D22";
                    path="M17,108 V42 H23 V108 Z M80,108 V42 H86 V108 Z M0,86 L109,81 V86 L0,91 Z M274,108 V72 H280 V55 H286 V42 H290 V19 H293 V42 H297 V55 H303 V72 H309 V108 Z";break;
                case "GB":
                    left="#467290";right="#C18A24";
                    path="M16,108 L38,25 41,108 Z M57,108 V57 H55 V52 H58 L66,32 74,52 H77 V57 H75 V108 Z";break;
                case "DE":
                    left="#527593";right="#079DBD";
                    path="M40,109 L46,53 48,14 50,53 56,109 Z M266,107 V68 L274,37 282,68 V77 L297,62 312,77 V68 L320,37 328,68 V107 Z";break;
                case "KR":
                    left="#894CCC";right="#227CD0";
                    path="M44,108 L48,55 38,51 38,44 48,42 50,16 52,42 62,44 62,51 52,55 56,108 Z M272,109 Q284,25 298,22 L300,49 305,21 Q312,51 314,109 Z";break;
            }
            var ink=new LinearGradientBrush((Color)ColorConverter.ConvertFromString(left),(Color)ColorConverter.ConvertFromString(right),0)
                {MappingMode=BrushMappingMode.Absolute,EndPoint=new Point(340,0)};
            dc.PushOpacity(.36);
            dc.DrawGeometry(ink,null,Geometry.Parse(region=="JP"?"M0,108 Q170,124 239,51 H254 Q285,96 340,100 V130 H0 Z":
                "M0,86 Q38,57 98,88 T221,85 Q281,48 340,80 V130 H0 Z"));
            dc.Pop();
            if(path!=""){
                dc.PushOpacity(.48);
                for(int i=0;i<34;i++){
                    int h=9+(i*31)%33;
                    dc.DrawRectangle(ink,null,new Rect(i*10,110-h,8,h));
                }
                dc.Pop();
                dc.DrawGeometry(ink,null,Geometry.Parse(path));
                if(region=="SG"||region=="GB")Wheel(dc,ink,region=="SG"?307:287,69);
                if(region=="DE")dc.DrawEllipse(ink,null,new Point(48,51),12,11);
                if(region=="GB")dc.DrawEllipse(Brushes.White,null,new Point(66,63),6,6);
                if(region=="HK")dc.DrawGeometry(null,new Pen(Brushes.White,1),Geometry.Parse("M23,49 L54,81 23,106 M41,30 V106 M23,81 L46,55"));
                if(region=="US"){
                    dc.DrawGeometry(null,new Pen(ink,1.7),Geometry.Parse("M0,72 L20,46 Q50,106 83,46 L110,74"));
                    for(int x=26;x<80;x+=6)dc.DrawLine(new Pen(ink,.9),new Point(x,76-.03*(x-51)*(x-51)),new Point(x,85));
                }
            }
            dc.DrawGeometry(null,new Pen(ink,1.2),Geometry.Parse("M0,109 Q40,105 90,110 T220,109 T340,108 M22,115 H76 M260,115 H308"));
            dc.Pop();
        }
    }
}
