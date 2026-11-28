# Trip meter photo benchmark

Run on macOS with Xcode. The harness compiles the same Vision reader used by the fill-up form. The local photos stay outside Git. To restore and verify the fixtures, then evaluate each split, run from the repository root:

```sh
python3 TestData/TripDisplays/fetch.py
bash TestData/TripDisplays/benchmark.sh development
bash TestData/TripDisplays/benchmark.sh holdout
```

The [manifest](manifest.json) records each source page, image URL, local SHA-256, dashboard family and manually transcribed reading. Both first-generation Insight photos share one split, as do all three third-generation Insight photos. Labels include values a person can establish from dashboard context even when the scanner requires stronger evidence. A missing label designates a negative photo.

A correct reading requires exact agreement on trip label, numeric distance and unit. A wrong reading counts any incorrect value offered for confirmation, including a reading on a negative photo. An omission means the scanner withheld a human-readable trip. Range and lifetime odometer photos test rejection.

## Results

macOS 27.2.1, Xcode 27.2. [Per-photo output](baseline-macos.txt).

| Split | Photos | Correct readings | Wrong readings | Omissions | Correct rejections |
|---|---:|---:|---:|---:|---:|
| Development | 2 | 0 | 0 | 1 | 1 |
| Holdout | 6 | 1 | 0 | 4 | 1 |

The final reader recovered Trip A at 128.5 km on a third-generation Insight. It missed the US Insight miles example, the second metric Insight, the older Insight and the Ridgeline. The segmented Citroën display produced a wrong digit during development with more permissive OCR. The final reader requires agreement between the original image and a crop and omits that photo. This small convenience sample offers limited evidence about real-world precision or recall. Camera capture and OCR on physical iPhones remain unmeasured.

## Photo credits

The five Commons derivatives use JPEG format with a maximum dimension of 1600 pixels. Original source links appear in the manifest.

- Citroën trip meter by Santeri Viinamäki and Insight real-time display by Wiki-ny-2007. [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/)
- Insight 717mpg by Accassidy. [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/)
- Acura TL by Deloreanman14 and Ridgeline by McChizzle. Both authors released their photos into the public domain.
- Third-generation Insight photos from Business Insider and MOTA remain subject to their source terms. The harness uses local copies for evaluation.

### Boxed trip indicators

The revised reader recovered the US Insight (Trip A, 1365.2 mi) and the second metric Insight (Trip A, 77.9 km). On the same eight photos, correct trip reads increased from 1/6 to 3/6, omissions fell from five to three, and both non-trip displays were still rejected. Neither version proposed a wrong value. See [revised per-photo results](badge-reader-macos.txt).

These Insight images informed this change. The original split names remain in the benchmark for reproducibility; the six images in the original holdout are now regression examples, not independent validation. Boxed Trip B and accuracy on new dashboard families still need real-photo testing.

On the iPhone 17 Pro simulator (iOS 26.4.1), the revised reader recovered the US Insight and the 77.9 km Insight. It omitted four readable trips, including the 128.5 km Insight, rejected both negative photos and proposed zero wrong values. Physical-camera results remain unverified.
