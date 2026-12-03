#import <Cocoa/Cocoa.h>
@interface Setup:NSObject <NSApplicationDelegate,NSWindowDelegate>
@property NSWindow *window;
@property NSTextField *detail;
@property NSButton *button;
@property NSProgressIndicator *progress;
@property NSTask *task;
@end
@implementation Setup
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    self.window=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,490,238) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    self.window.backgroundColor=[NSColor colorWithSRGBRed:0.975 green:0.968 blue:0.947 alpha:1]; self.window.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua]; self.window.title=@"录唱 · 阿乡版 · 安装"; self.window.delegate=self;
    NSView *v=self.window.contentView;
    NSTextField *title=[NSTextField labelWithString:@"录唱 · 阿乡版"];
    title.frame=NSMakeRect(26,165,445,39);title.font=([NSFont fontWithName:@"Songti SC" size:27] ?: [NSFont systemFontOfSize:27]); [v addSubview:title];
    self.detail=[NSTextField wrappingLabelWithString:@"首次安装需要联网下载录唱工具和 MultiPost。"];
    self.detail.frame=NSMakeRect(27,90,435,65); [v addSubview:self.detail];
    self.progress=[[NSProgressIndicator alloc]initWithFrame:NSMakeRect(28,73,432,6)];self.progress.indeterminate=YES;self.progress.hidden=YES;[v addSubview:self.progress];
    self.button=[NSButton buttonWithTitle:@"开始安装" target:self action:@selector(start:)];self.button.frame=NSMakeRect(350,23,110,33);self.button.keyEquivalent=@"\r";self.button.bezelColor=[NSColor blackColor]; [v addSubview:self.button];
    NSButton *log=[NSButton buttonWithTitle:@"查看安装日志" target:self action:@selector(showLog:)];log.frame=NSMakeRect(25,23,120,33);[v addSubview:log];
    [self.window center];[self.window makeKeyAndOrderFront:nil];[NSApp activateIgnoringOtherApps:YES];
}
- (void)showLog:(id)sender {
    NSString *path=[@"~/Library/Logs/ShengJian-install.log" stringByExpandingTildeInPath];
    if([[NSFileManager defaultManager]fileExistsAtPath:path])[[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:path]];
}
- (void)start:(id)sender {
    if(self.task.running)return;
    self.button.enabled=NO;self.detail.stringValue=@"正在检查系统和已安装组件…";self.progress.hidden=NO;[self.progress startAnimation:nil];
    self.task=[NSTask new];self.task.executableURL=[NSURL fileURLWithPath:@"/bin/bash"];
    self.task.arguments=@[[NSBundle.mainBundle pathForResource:@"install" ofType:@"sh"]];
    NSPipe *pipe=[NSPipe pipe];self.task.standardOutput=pipe;self.task.standardError=pipe;
    pipe.fileHandleForReading.readabilityHandler=^(NSFileHandle *fh){
        NSData *d=fh.availableData;if(!d.length){fh.readabilityHandler=nil;return;}
        NSString *str=[[NSString alloc]initWithData:d encoding:NSUTF8StringEncoding];
        for(NSString *line in [str componentsSeparatedByString:@"\n"]){
            if(![line hasPrefix:@"STUDIO "])continue;
            dispatch_async(dispatch_get_main_queue(),^{self.detail.stringValue=[line substringFromIndex:7];});
        }
    };
    self.task.terminationHandler=^(NSTask *t){dispatch_async(dispatch_get_main_queue(),^{
        [self.progress stopAnimation:nil];self.progress.hidden=YES;self.button.enabled=YES;
        if(t.terminationStatus==0){self.detail.stringValue=@"安装完成，录唱 · 阿乡版已打开。之后从「应用程序」启动即可。";self.button.title=@"关闭";self.button.action=@selector(finish:);}
        else {self.detail.stringValue=t.terminationStatus==75?@"请先在系统弹窗完成 Apple 命令行工具安装，再点「继续安装」。":@"安装未完成。请查看安装日志，解决提示的问题后再试。";self.button.title=@"继续安装";}
    });};
    NSError *error=nil;if(![self.task launchAndReturnError:&error]){self.detail.stringValue=error.localizedDescription;self.button.enabled=YES;}
}
- (void)finish:(id)sender { [NSApp terminate:nil]; }
- (BOOL)windowShouldClose:(NSWindow *)sender {if(self.task.running){NSBeep();return NO;}return YES;}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender{return YES;}
@end
int main(int argc,const char **argv){@autoreleasepool{NSApplication *app=[NSApplication sharedApplication];Setup *setup=[Setup new];app.delegate=setup;[app run];}return 0;}

