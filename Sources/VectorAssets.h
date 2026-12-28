#pragma once
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#include "SymbolPath.hpp"
// Decode a monochrome SVG or the Regular-M drawing from a symbol template.
@interface IPMSymbolReader : NSObject<NSXMLParserDelegate>
@property(nonatomic) BOOL symbol;
@property(nonatomic) NSInteger depth;
@property(nonatomic,strong) NSMutableArray *paths;
@end
@implementation IPMSymbolReader
- (void)parser:(NSXMLParser *)p didStartElement:(NSString *)element namespaceURI:(NSString *)ns qualifiedName:(NSString *)q attributes:(NSDictionary *)a {
    if(self.symbol && !self.depth){
        if([element isEqual:@"g"] && [a[@"id"] isEqual:@"Regular-M"])self.depth=1;
        return;
    }
    self.depth+=1;
    if(a[@"transform"] || [@[@"image",@"rect",@"circle",@"use",@"ellipse",@"polygon",@"line",@"text"] containsObject:element]){
        [p abortParsing];return;
    }
    if([element isEqual:@"path"] && [a[@"d"] length])[self.paths addObject:a[@"d"]];
}
- (void)parser:(NSXMLParser *)p didEndElement:(NSString *)e namespaceURI:(NSString *)ns qualifiedName:(NSString *)q {
    if(self.depth)self.depth-=1;
}
@end
static NSData *IPMVectorPNG(NSData *data,BOOL pdf,BOOL symbol,int scale){
    CGMutablePathRef path=CGPathCreateMutable();
    CGPDFDocumentRef document=nullptr;
    CGPDFPageRef page=nullptr;
    CGRect box=CGRectZero;
    CGFloat ratio=scale;
    if(pdf){
        CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
        if(provider){document=CGPDFDocumentCreateWithProvider(provider);CGDataProviderRelease(provider);}
        if(document)page=CGPDFDocumentGetPage(document,1);
        if(page)box=CGPDFPageGetBoxRect(page,kCGPDFCropBox);
    }else{
        IPMSymbolReader *reader=[IPMSymbolReader new];reader.symbol=symbol;reader.paths=[NSMutableArray array];
        NSXMLParser *parser=[[NSXMLParser alloc] initWithData:data];parser.delegate=reader;parser.shouldResolveExternalEntities=NO;
        if([[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] containsString:@"<!ENTITY"] || ![parser parse]){
            CGPathRelease(path);return nil;
        }
        for(NSString *line in reader.paths){
            if(!ipm::symbolPath(line.UTF8String,[&](char op,const double *v){
                if(op=='M')CGPathMoveToPoint(path,nullptr,v[0],v[1]);
                if(op=='L')CGPathAddLineToPoint(path,nullptr,v[0],v[1]);
                if(op=='C')CGPathAddCurveToPoint(path,nullptr,v[0],v[1],v[2],v[3],v[4],v[5]);
                if(op=='Q')CGPathAddQuadCurveToPoint(path,nullptr,v[0],v[1],v[2],v[3]);
                if(op=='Z')CGPathCloseSubpath(path);
            })){CGPathRelease(path);return nil;}
        }
        box=CGPathGetPathBoundingBox(path);
        if(symbol && box.size.height>0)ratio=scale*22.0/box.size.height;
    }
    double width=ceil(box.size.width*ratio),height=ceil(box.size.height*ratio);
    NSMutableData *output=nil;
    if(width>0 && height>0 && width*height<=16777216 && isfinite(ratio)){
        CGColorSpaceRef rgb=CGColorSpaceCreateDeviceRGB();
        CGContextRef ctx=CGBitmapContextCreate(nullptr,(size_t)width,(size_t)height,8,0,rgb,kCGImageAlphaPremultipliedLast);
        CGColorSpaceRelease(rgb);
        if(ctx){
            if(page){
                CGContextConcatCTM(ctx,CGPDFPageGetDrawingTransform(page,kCGPDFCropBox,CGRectMake(0,0,width,height),0,true));
                CGContextDrawPDFPage(ctx,page);
            }else{
                CGContextTranslateCTM(ctx,0,height);CGContextScaleCTM(ctx,ratio,-ratio);
                CGContextTranslateCTM(ctx,-box.origin.x,-box.origin.y);
                CGContextAddPath(ctx,path);CGContextFillPath(ctx);
            }
            CGImageRef image=CGBitmapContextCreateImage(ctx);
            if(image){
                output=[NSMutableData data];
                CGImageDestinationRef dest=CGImageDestinationCreateWithData((__bridge CFMutableDataRef)output,CFSTR("public.png"),1,nullptr);
                if(dest){
                    CGImageDestinationAddImage(dest,image,nullptr);
                    if(!CGImageDestinationFinalize(dest))output=nil;
                    CFRelease(dest);
                }else output=nil;
                CGImageRelease(image);
            }
            CGContextRelease(ctx);
        }
    }
    if(document)CGPDFDocumentRelease(document);
    CGPathRelease(path);return output;
}
