#import "DesktopDarkMaskRootListController.h"
#import <UIKit/UIKit.h>
#import <spawn.h>
#import <unistd.h>

extern char **environ;

@interface DesktopDarkMaskRootListController ()
- (void)doRespring;
@end

@implementation DesktopDarkMaskRootListController

- (NSBundle *)bundle {
    return [NSBundle bundleForClass:[self class]];
}

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

// 「注销 SpringBoard（重启用户空间）」：仅本插件提供，弹确认后执行。
// rootless 环境下 killall 在 /var/jb/usr/bin，PATH 里通常也有，双路径兜底。
- (void)respring {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"注销 SpringBoard"
                                                                 message:@"将重启用户空间使设置立即生效，确定继续？"
                                                          preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction *cancel = [UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil];
    __weak typeof(self) weakSelf = self;
    UIAlertAction *confirm = [UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
        [weakSelf doRespring];
    }];
    [alert addAction:cancel];
    [alert addAction:confirm];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)doRespring {
    char * const argv[] = { "killall", "-9", "SpringBoard", NULL };
    const char *paths[] = { "/var/jb/usr/bin/killall", "/usr/bin/killall", NULL };
    for (int i = 0; paths[i] != NULL; i++) {
        if (access(paths[i], X_OK) != 0) continue;
        pid_t pid = -1;
        if (posix_spawn(&pid, paths[i], NULL, NULL, argv, environ) == 0) {
            return;
        }
    }
    // 兜底：直接 system()（rootless 下 SpringBoard 属 mobile 用户，无需提权）
    system("killall -9 SpringBoard");
}

// 「关注插件作者」：先试酷安 App，失败回退浏览器
- (void)followAuthor {
    NSURL *appURL = [NSURL URLWithString:@"coolmarket://u/3537755"];
    NSURL *webURL = [NSURL URLWithString:@"http://www.coolapk.com/u/3537755"];
    UIApplication *app = [UIApplication sharedApplication];
    [app openURL:appURL options:@{} completionHandler:^(BOOL success) {
        if (!success) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [app openURL:webURL options:@{} completionHandler:nil];
            });
        }
    }];
}

@end
