# Flight Speed Estimation

MoveApps

Github repository: *github.com/movestore/Flight-Speed-Estimation*

## Description
Estimates for each track the typical speed of flight and of non-flight behaviour, and the speed that separates the two. Optionally passes on only the flight locations.

## Documentation
Many animals, in particular birds, move either slowly (resting, walking, foraging) or fast (flying). For each track, the App estimates the typical slow and fast speed and the speed that separates them. Locations above this speed are considered flight, and the App reports their average speed and its variation. Results are summarised over all tracks.

The App uses the ground speed recorded by the tracking device. If the data do not contain it, the App can calculate the speed from the distance and time between consecutive locations.

The results are shown as a speed histogram per track and in a table. The user can choose whether the App passes on all data or only the flight locations.

The results are only meaningful if the speeds of a track really form two groups. This needs frequent locations and enough time spent flying. Always check the histograms before using the results.

### Application scope
#### Generality of App usability
This App was developed for any taxonomic group, but is most useful for flying animals.

#### Required data properties
Ground speed, or locations from which it can be calculated. Frequent locations (seconds to minutes apart), enough flight, and at least 30 speed values per track.

### Input type
`move2::move2_loc`

### Output type
`move2::move2_loc`

### Artefacts
`Modes_Histogrammes.pdf`: One page per track with the histogram of speeds and the fitted density curve. The typical slow and fast speeds (mode1, mode2) are shown as dashed lines, the separating speed (antimode) as a dotted line.

`groundspeed_modes.csv`: Table with one row per track and the columns:
- `trackID`: track identifier
- `mode1`: typical speed of non-flight behaviour
- `antimode`: speed separating non-flight from flight
- `mode2`: typical flight speed
- `mean.above.antimode`: mean speed of the flight locations
- `sd.above.antimode`: standard deviation of the speed of the flight locations

Three rows at the end give the `mean`, `sd` and `median` of each column across tracks. The median is less affected by single poorly fitted tracks than the mean. All speeds are in the unit of the speed variable of the input data (m/s if calculated by the App).

### Settings
`Output data specification` (retdata): Choose `All data` to pass on the full data set, or `Only flight locations` to pass on only the locations with a speed above the separating speed (antimode) of their track. Default: `All data`.

`Ground speed calculation` (speed_calc): Only used if the data contain no ground speed. Choose `Yes` to calculate the speed from the distance and time between consecutive locations, or `No` to pass on the input data without analysis. Default: `Yes`.

### Changes in output data
The App filters the data to the flight locations if selected. If the speed is calculated, the column `calculated_ground_speed` (m/s) is added. Otherwise, the input data remain unchanged.

### Errors and null handling
**No ground speed:** With `Ground speed calculation` = `No`, the input data are returned unchanged.

**Tracks that cannot be analysed:** Tracks with fewer than 30 speed values, or where the estimation fails, get NA values and are skipped; the other tracks are analysed.

**Missing values:** Locations without speed are ignored. If no track has flight locations, an empty data set is returned.

**Common error:** If a track's speeds do not form two clear groups (e.g. infrequent locations, little or constant flight), the results are not meaningful. Check the histograms.

**Note in the log:** "artificial modes may have been created in the tails" appears for every data set and does not indicate a problem.

### Technical details
- Modes and antimode are estimated per track with `multimode::locmodes(mod0 = 2)`.
- Speed: `ground_speed` or `ground.speed` if present, otherwise `move2::mt_speed()` on longitude/latitude (step speed).
- Speeds at or above the 0.999 quantile are excluded from the estimation and from `mean.above.antimode`/`sd.above.antimode`, but not from the flight locations.
