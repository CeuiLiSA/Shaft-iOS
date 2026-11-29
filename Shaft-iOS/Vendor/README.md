# ncnn for iOS

The static XCFramework uses Tencent ncnn 20261020 source and the BSD 3-Clause license in `ncnn-LICENSE.txt`. It contains iOS arm64 and iOS Simulator arm64/x86_64 slices. Its CPU build uses the layers needed by the two image enhancement models. OpenMP, Vulkan, runtime architecture dispatch, and advanced ARM instructions are disabled.

The model parameter and weight files are from the corresponding Android Pixiv-Shaft packages. The in-app tools use the x2 Real-ESRGAN anime model and the Real-CUGAN Pro x2 no-denoise model on the device. Real-CUGAN processes a bounded whole image to preserve the model's global average pooling. Real-ESRGAN uses overlapping tiles.
