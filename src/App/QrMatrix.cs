using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace CareyClash.App
{
    // QR Model 2, byte mode. ECC and block counts indexed by version. Mask 0.
    internal sealed class QrMatrix
    {
        static readonly int[][] Ecc={new[]{0,7,10,15,20,26,18,20,24,30,18},new[]{0,10,16,26,18,24,16,18,22,22,26}};
        static readonly int[][] Blocks={new[]{0,1,1,1,1,1,2,2,2,2,4},new[]{0,1,1,1,2,2,4,4,4,5,5}};
        static readonly int[] Total={0,26,44,70,100,134,172,196,242,292,346};
        readonly int n;
        readonly bool[,] fixedCell;
        internal readonly bool[,] Dark;

        static int Mul(int a,int b)
        {
            int v=0;
            while(b>0){if((b&1)!=0)v^=a;b>>=1;a=(a<<1)^((a&128)!=0?0x11d:0);}
            return v;
        }
        static IEnumerable<int> Interleave(List<int> data,int groups,int ecc)
        {
            int[] generator={1};
            int root=1;
            for(int i=0;i<ecc;i++){
                int[] next=new int[i+2];
                for(int k=0;k<=i;k++){next[k]^=generator[k];next[k+1]^=Mul(generator[k],root);}
                generator=next;root=Mul(root,2);
            }
            var chunks=new List<int[]>();var parity=new List<int[]>();
            int pos=0;
            for(int g=0;g<groups;g++){
                int len=data.Count/groups+(g>=groups-data.Count%groups?1:0);
                int[] block=data.GetRange(pos,len).ToArray();pos+=len;
                chunks.Add(block);
                int[] work=new int[len+ecc];block.CopyTo(work,0);
                for(int j=0;j<len;j++){
                    int lead=work[j];
                    for(int k=0;k<=ecc;k++)work[j+k]^=Mul(lead,generator[k]);
                }
                parity.Add(work.Skip(len).ToArray());
            }
            foreach(var group in new[]{chunks,parity})
                for(int i=0;i<group.Last().Length;i++)foreach(var block in group)if(i<block.Length)yield return block[i];
        }
        void Set(int x,int y,bool dark)
        {
            if(x<0||y<0||x>=n||y>=n)return;
            fixedCell[x,y]=true;Dark[x,y]=dark;
        }
        void Finder(int cx,int cy)
        {
            for(int y=-4;y<=4;y++)for(int x=-4;x<=4;x++){
                int d=Math.Max(Math.Abs(x),Math.Abs(y));Set(cx+x,cy+y,d==3||d<2);
            }
        }
        static int Bch(int data,int shift,int polynomial)
        {
            int remainder=data<<shift;
            for(int i=5;i>=0;i--)if((remainder&(1<<(i+shift)))!=0)remainder^=polynomial<<i;
            return (data<<shift)|remainder;
        }
        internal QrMatrix(string text,bool medium=true)
        {
            byte[] bytes=Encoding.UTF8.GetBytes(text);
            int level=medium?1:0,v=1,capacity;
            for(;;v++){
                if(v>10)throw new ArgumentException("QR too long");
                capacity=Total[v]-Blocks[level][v]*Ecc[level][v];
                if(bytes.Length+(v<10?2:3)<=capacity)break;
            }
            var bits=new List<int>();
            Action<int,int> append=(value,width)=>{for(int i=width-1;i>=0;i--)bits.Add((value>>i)&1);};
            append(4,4);append(bytes.Length,v<10?8:16);
            foreach(byte b in bytes)append(b,8);
            append(0,4);
            var words=new List<int>();
            for(int i=0;i<bits.Count;i+=8)words.Add(bits.GetRange(i,8).Aggregate(0,(a,b)=>a*2+b));
            for(int p=0;words.Count<capacity;p++)words.Add(p%2==0?236:17);
            bits.Clear();
            foreach(int b in Interleave(words,Blocks[level][v],Ecc[level][v]))append(b,8);
            n=17+4*v;Dark=new bool[n,n];fixedCell=new bool[n,n];
            for(int i=0;i<n;i++){Set(i,6,i%2==0);Set(6,i,i%2==0);}
            Finder(3,3);Finder(n-4,3);Finder(3,n-4);
            if(v>1){
                int[] centers=v<7?new[]{6,n-7}:new[]{6,new[]{22,24,26,28}[v-7],n-7};
                foreach(int x in centers)foreach(int y in centers){
                    if(x==6&&(y==6||y==n-7)||y==6&&x==n-7)continue;
                    for(int a=-2;a<=2;a++)for(int b=-2;b<=2;b++)
                        Set(x+a,y+b,Math.Max(Math.Abs(a),Math.Abs(b))!=1);
                }
            }
            if(v>=7){
                int ver=Bch(v,12,0x1f25);
                for(int i=0;i<18;i++){
                    int a=n-11+i%3,b=i/3;bool on=((ver>>i)&1)!=0;Set(a,b,on);Set(b,a,on);
                }
            }
            int format=Bch(medium?0:8,10,0x537)^0x5412;
            for(int i=0;i<15;i++){
                bool on=((format>>i)&1)!=0;
                if(i<8)Set(8,i<6?i:i+1,on);else Set(i==8?7:14-i,8,on);
                if(i<8)Set(n-1-i,8,on);else Set(8,n-15+i,on);
            }
            Set(8,n-8,true);
            int index=0,step=-1;
            for(int pair=n-1;pair>0;pair-=2){
                if(pair==6)pair--;
                for(int row=0;row<n;row++)for(int col=pair;col>=pair-1;col--){
                    int y=step<0?n-1-row:row;
                    if(fixedCell[col,y])continue;
                    Dark[col,y]=(index<bits.Count&&bits[index]==1)^((col+y)%2==0);
                    index++;
                }
                step=-step;
            }
            if(index<bits.Count||index>bits.Count+7)throw new InvalidOperationException();
        }
        internal WriteableBitmap Bitmap(int scale)
        {
            int w=(n+8)*scale;
            var pixels=Enumerable.Repeat((byte)255,w*w).ToArray();
            for(int i=4*scale;i<w-4*scale;i++)for(int j=4*scale;j<w-4*scale;j++)
                if(Dark[i/scale-4,j/scale-4])pixels[j*w+i]=0;
            var bitmap=new WriteableBitmap(w,w,96,96,PixelFormats.Gray8,null);
            bitmap.WritePixels(new System.Windows.Int32Rect(0,0,w,w),pixels,w,0);bitmap.Freeze();return bitmap;
        }
    }
}
