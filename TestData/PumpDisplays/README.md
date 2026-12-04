# Pump display photos

The collection contains 51 real pump photos with readings transcribed from the displays. The original nine are in the 37-photo development set. The 14-photo holdout is available for checking changes after tuning.

[The manifest](manifest.json) records the expected US gallons, sale in USD, and visible price per gallon where the photo establishes it. Decimal values are strings to preserve the displayed precision. A missing field means the photo does not establish that value for the app. Litre displays, grade-price panels, and scenes without legible transactions test when the scanner should leave the form blank.

Photos are stored locally in `images/` and ignored by Git. The manifest records the source page, image URL where available, known attribution, and SHA-256 for each downloaded file. The photos retain their source terms.

## Benchmark

Run from the repository root on a Mac with Xcode. The benchmark compiles the app's reader and uses macOS Vision.

```sh
bash TestData/PumpDisplays/benchmark.sh development
bash TestData/PumpDisplays/benchmark.sh holdout
```

The output reports each photo's prediction and a count for each outcome. Complete scans have verified gallons and sale, plus a compatible price per gallon. The incorrect count includes guessed values for unreadable fields and values returned for unsupported units. Manual outcomes count cases with readable gallons the scanner left blank. Correct rejections count cases where the image supplies no supported transaction readings.

The [development baseline](baseline-macos.txt) was recorded on macOS 27.2.1 with Xcode 27.2.
