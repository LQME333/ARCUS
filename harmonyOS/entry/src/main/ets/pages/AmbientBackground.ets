import { AMBIENT_RATE } from '../model/Protocol';
// From Uiverse.io by Codewithvinay - https://uiverse.io/Codewithvinay/afraid-dodo-14
// MIT License, Copyright (c) Codewithvinay (Anonymous)
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

@Component
export struct AmbientBackground {
  @Prop @Watch('updateMotion') animated: boolean = false;
  @State private glowAtPeak: boolean = false;

  aboutToAppear(): void { this.updateMotion(); }

  private updateMotion(): void {
    if (this.animated === this.glowAtPeak) { return; }
    const options: AnimateParam = this.animated ?
      { duration: 6200, curve: Curve.EaseInOut, iterations: -1, playMode: PlayMode.Alternate,
        expectedFrameRateRange: AMBIENT_RATE } :
      { duration: 0 };
    this.getUIContext().animateTo(options, (): void => { this.glowAtPeak = this.animated; });
  }

  @Builder
  private light(color: ResourceColor, fade: ResourceColor, x: string, y: string) {
    Row() {}
      .width('100%')
      .height('100%')
      .radialGradient({
        center: [x, y],
        radius: '88%',
        colors: [[color, 0], [fade, 1]]
      })
      .opacity(this.glowAtPeak ? 1 : 0.87)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  build() {
    Stack() {
      this.light($r('app.color.ambient_violet'), '#008D69E1', '0%', '9%')
      this.light($r('app.color.ambient_orange'), '#00F3AD71', '100%', '43%')
      Row() {}
        .width('100%')
        .height('100%')
        .radialGradient({
          center: ['-20%', '3%'], radius: '100%',
          colors: [['#00FBDFCA', 0], ['#00FBDFCA', 0.43],
            [$r('app.color.ambient_rim'), 0.58], ['#00FBDFCA', 0.74]]
        })
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    }
    .width('100%')
    .height('100%')
    .linearGradient({
      angle: 150,
      colors: [[$r('app.color.screen_top'), 0], [$r('app.color.screen_bottom'), 1]]
    })
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .accessibilityLevel('no-hide-descendants')
    .hitTestBehavior(HitTestMode.None)
  }
}
