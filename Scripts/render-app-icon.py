#!/usr/bin/env python3
"""Render an original, opaque blueprint/code-tool icon. No third-party assets."""
import math
import pathlib
import struct
import sys
import zlib

N=1024
out=pathlib.Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
pixels=bytearray(N*N*3)
def blend(x,y,color,alpha):
    if not (0<=x<N and 0<=y<N) or alpha<=0: return
    i=(y*N+x)*3
    a=min(1.,alpha)
    for k in range(3):
        pixels[i+k]=round(pixels[i+k]*(1-a)+color[k]*a)
def stroke(a,b,width,color,opacity=1.0):
    ax,ay=a; bx,by=b
    dx,dy=bx-ax,by-ay
    denom=dx*dx+dy*dy or 1
    r=width/2
    for y in range(max(0,int(min(ay,by)-r-2)),min(N,int(max(ay,by)+r+3))):
        for x in range(max(0,int(min(ax,bx)-r-2)),min(N,int(max(ax,bx)+r+3))):
            t=max(0.,min(1.,((x+.5-ax)*dx+(y+.5-ay)*dy)/denom))
            d=math.hypot(x+.5-ax-t*dx,y+.5-ay-t*dy)
            if d<r+.75: blend(x,y,color,opacity*max(0.,min(1.,r+.75-d)))
# Edge-to-edge blue gradient: iOS applies the corner mask itself.
for y in range(N):
    for x in range(N):
        t=(y*.78+x*.22)/(N-1)
        glow=max(0.,1-math.hypot(x-230,y-160)/850)*.25
        rgb=(round(5+18*(1-t)+18*glow),round(72+118*(1-t)+45*glow),round(218+28*(1-t)))
        i=(y*N+x)*3
        pixels[i:i+3]=bytes(rgb)
# Blueprint grid, contained safely inside the icon.
for v in range(160,865,80):
    stroke((v,160),(v,864),2,(190,230,255),.12)
    stroke((160,v),(864,v),2,(190,230,255),.12)
# Frame with rounded corners built from straight and short arc segments.
points=[]
for cx,cy,start in [(224,224,180),(800,224,270),(800,800,0),(224,800,90)]:
    for angle in range(start,start+91,5):
        rad=math.radians(angle)
        points.append((cx+64*math.cos(rad),cy+64*math.sin(rad)))
for a,b in zip(points,points[1:]+points[:1]):
    stroke(a,b,5,(177,228,255),.45)
# Code brackets and a tool-shaped slash. Subtle shadows add depth.
for a,b in [((374,342),(211,512)),((211,512),(374,682)),((650,342),(813,512)),((813,512),(650,682))]:
    stroke((a[0]+7,a[1]+10),(b[0]+7,b[1]+10),79,(4,46,135),.55)
    stroke(a,b,70,(243,250,255))
stroke((434,747),(592,282),100,(6,42,125),.6)
stroke((426,737),(584,272),80,(26,54,100))
stroke((417,726),(575,263),30,(116,185,235),.65)
# A compact silver hammer head at the top of the handle.
stroke((493,245),(658,303),97,(9,58,145),.45)
stroke((490,232),(660,290),84,(183,209,231))
stroke((489,221),(659,279),29,(246,251,255))
stroke((661,275),(681,240),68,(213,230,244))
def chunk(kind,data):
    return struct.pack(">I",len(data))+kind+data+struct.pack(">I",zlib.crc32(kind+data)&0xffffffff)
raw=b"".join(b"\0"+pixels[y*N*3:(y+1)*N*3] for y in range(N))
png=b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",N,N,8,2,0,0,0))+chunk(b"IDAT",zlib.compress(raw,9))+chunk(b"IEND",b"")
(out/"AppIcon1024.png").write_bytes(png)
print("Rendered original ipmlxd icon, 1024×1024 RGB")
