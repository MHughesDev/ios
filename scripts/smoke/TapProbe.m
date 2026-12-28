// A visible assertion for the live simulator smoke test. No network, files or permissions.
#import <UIKit/UIKit.h>

@interface TapProbe : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation TapProbe
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    UIViewController *page = [UIViewController new];
    page.view.backgroundColor = UIColor.redColor;
    [page.view addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)]];
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = page;
    [self.window makeKeyAndVisible];
    return YES;
}
- (void)tapped:(UITapGestureRecognizer *)tap {
    tap.view.backgroundColor = UIColor.greenColor;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(TapProbe.class));
    }
}
