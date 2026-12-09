# Frame generation in detail

How the two methods work, and where every millisecond of the delay goes. All numbers measured on an M-series Mac at 1080p60 unless stated otherwise.

A console game that renders at 30 FPS sends the Mac 60 pictures a second, but only every second one is new — the other is a repeat. Tween fills that empty moment with a frame the game never rendered, so the picture moves at 60.

| Method | What it does | Does the work | Mac delay | Best for |
|---|---|---|---|---|
| **Off** | Shows the newest real frame the instant it arrives. | — | ~3.4 ms | 60 FPS games, the cleanest picture |
| **Neural** | *Interpolation.* Holds the newest real frame, asks Apple's [low-latency frame interpolation model](https://developer.apple.com/documentation/videotoolbox/vtlowlatencyframeinterpolationconfiguration) for the picture halfway between the last two real frames, shows that, then shows the real one half a gap later. | [VideoToolbox](https://developer.apple.com/documentation/videotoolbox) on the **Neural Engine** (ANE) and GPU | ~37 ms | 30 FPS games: smooth and clean |
| **Lookahead** 🧪 | *Extrapolation.* Shows the real frame immediately, then predicts the next one from the camera's motion and warps it on the GPU. Tween's own method — the motion field is Apple's. | [Vision optical flow](https://developer.apple.com/documentation/vision/vngenerateopticalflowrequest) + [Metal](https://developer.apple.com/metal/) | ~5 ms | fast games where delay matters more than a perfect edge |

The two differ in a way you can see:

- **Interpolation** knows what happens on *both* sides of the frame it makes, so the picture stays true — even thin detail like hair. The price is time: the real frame has to wait while the model works, so ~37 ms instead of ~5.
- **Extrapolation** can only look backwards. It is fast, but a guess can smear at the edges, on the HUD, and on fast-moving characters. It is also the only one of the two that can fill a 60 FPS game's 8 ms gap, since Neural needs ~16 ms.

**Target** decides how much is generated: 60 fills 30 FPS games and leaves 60 FPS games alone; 90 aims for three frames per gap and takes whatever the model can finish in time. **Motion guard** throws the generated frame away in very fast camera turns, where any interpolation glitches, and shows the real frame at once.

<img src=".github/assets/methods.svg" alt="Timeline: real frames P and R 33 ms apart; Neural's generated frame can only appear after R arrives, while Lookahead's predicted frame appears right after P" width="100%">

The model is Apple's: [VideoToolbox's frame processor](https://developer.apple.com/videos/play/wwdc2025/300/), which Apple describes as a machine-learning video effect — on Apple Silicon that kind of model runs on the Neural Engine, the block in the chip built for it. Tween ships no network of its own. What Tween adds is the timing: the zero-copy pixel paths, the even spacing, the motion guard, the split-screen recording, and the fallbacks when the machine can't keep up.
