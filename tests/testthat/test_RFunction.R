library(moveapps)

# input3: 1 stork, 5 tracks (one per deployment), no ground speed column
test_data <- test_data("input3_move2loc_LatLon.rds")

# write artefacts to a temporary folder (appArtifactPath pastes the name onto this path)
artifact_dir <- file.path(tempdir(), "artifacts")
dir.create(artifact_dir, showWarnings = FALSE)
Sys.setenv(APP_ARTIFACTS_DIR = paste0(artifact_dir, "/"))

read_modes <- function() read.csv(file.path(artifact_dir, "groundspeed_modes.csv"))

# test data with a synthetic bimodal ground speed (m/s): ~70% slow, ~30% fast
with_ground_speed <- function(data, units = TRUE) {
  set.seed(42)
  n <- nrow(data)
  fast <- runif(n) < 0.3
  gs <- ifelse(fast, rnorm(n, 12, 1.5), abs(rnorm(n, 0.5, 0.3)))
  data$ground_speed <- if (units) units::set_units(gs, m / s) else gs
  data
}

# every returned location lies above the antimode of its track
expect_above_antimode <- function(result, modes, col) {
  gs <- units::drop_units(units::set_units(result[[col]], m / s))
  anti <- modes$antimode[match(as.character(mt_track_id(result)), modes$trackID)]
  expect_true(all(!is.na(anti)))
  expect_true(all(gs > anti))
}

test_that("missing ground speed and no calculation returns the input unchanged", {
  actual <- rFunction(data = test_data, retdata = "all", speed_calc = "no")
  expect_identical(actual, test_data)
})

test_that("calculated speed: 'all' keeps every row, order and projection", {
  actual <- suppressWarnings(rFunction(data = test_data, retdata = "all", speed_calc = "yes"))
  expect_equal(nrow(actual), nrow(test_data))
  expect_identical(mt_time(actual), mt_time(test_data))
  expect_identical(mt_track_id(actual), mt_track_id(test_data))
  expect_equal(sf::st_crs(actual), sf::st_crs(test_data))
  expect_true("calculated_ground_speed" %in% names(actual))
  expect_equal(units::deparse_unit(actual$calculated_ground_speed), "m s-1")
})

test_that("artefacts are written with one row per track plus mean and sd", {
  suppressWarnings(rFunction(data = test_data, retdata = "all", speed_calc = "yes"))
  expect_true(file.exists(file.path(artifact_dir, "Modes_Histogrammes.pdf")))
  modes <- read_modes()
  expect_named(modes, c("trackID", "mode1", "antimode", "mode2",
                        "mean.above.antimode", "sd.above.antimode"))
  expect_setequal(modes$trackID, c(unique(as.character(mt_track_id(test_data))), "mean", "sd", "median"))
})

test_that("summary rows give mean, sd and median across tracks", {
  suppressWarnings(rFunction(data = with_ground_speed(test_data), retdata = "all", speed_calc = "yes"))
  modes <- read_modes()
  tracks <- modes[!modes$trackID %in% c("mean", "sd", "median"), ]
  for (col in names(modes)[-1]) {
    expect_equal(modes[[col]][modes$trackID == "mean"], mean(tracks[[col]], na.rm = TRUE))
    expect_equal(modes[[col]][modes$trackID == "sd"], sd(tracks[[col]], na.rm = TRUE))
    expect_equal(modes[[col]][modes$trackID == "median"], median(tracks[[col]], na.rm = TRUE))
  }
})

test_that("calculated speed: 'flight' returns only locations above the track antimode", {
  actual <- suppressWarnings(rFunction(data = test_data, retdata = "flight", speed_calc = "yes"))
  expect_gt(nrow(actual), 0)
  expect_lt(nrow(actual), nrow(test_data))
  expect_above_antimode(actual, read_modes(), "calculated_ground_speed")
})

test_that("mean and sd above the antimode exclude the upper 0.1% outliers", {
  data <- with_ground_speed(test_data)
  actual <- suppressWarnings(rFunction(data = data, retdata = "flight", speed_calc = "yes"))
  modes <- read_modes()
  gs <- units::drop_units(data$ground_speed)
  id <- as.character(mt_track_id(data))
  for (k in unique(as.character(mt_track_id(actual)))) {
    x <- gs[id == k]
    x <- x[x < quantile(x, 0.999)]
    above <- x[x > modes$antimode[modes$trackID == k]]
    expect_equal(modes$mean.above.antimode[modes$trackID == k], mean(above))
    expect_equal(modes$sd.above.antimode[modes$trackID == k], sd(above))
  }
})

test_that("an existing ground_speed column is used and no speed is calculated", {
  data <- with_ground_speed(test_data)
  actual <- suppressWarnings(rFunction(data = data, retdata = "flight", speed_calc = "yes"))
  expect_false("calculated_ground_speed" %in% names(actual))
  expect_gt(nrow(actual), 0)
  expect_above_antimode(actual, read_modes(), "ground_speed")
  # the synthetic flight peak lies near 12 m/s
  modes <- read_modes()
  expect_equal(modes$mode2[modes$trackID == "mean"], 12, tolerance = 0.1)
})

test_that("ground speed without units gives the same result as with units", {
  with_units <- suppressWarnings(rFunction(with_ground_speed(test_data, units = TRUE), "flight", "yes"))
  modes_units <- read_modes()
  no_units <- suppressWarnings(rFunction(with_ground_speed(test_data, units = FALSE), "flight", "yes"))
  expect_equal(nrow(no_units), nrow(with_units))
  expect_equal(read_modes(), modes_units)
})

test_that("a track without ground speed does not stop the App", {
  data <- with_ground_speed(test_data)
  # blank the largest track, which would otherwise be fitted
  empty_id <- names(which.max(table(as.character(mt_track_id(data)))))
  data$ground_speed[as.character(mt_track_id(data)) == empty_id] <- NA
  actual <- suppressWarnings(rFunction(data = data, retdata = "flight", speed_calc = "yes"))
  modes <- read_modes()
  expect_true(is.na(modes$antimode[modes$trackID == empty_id]))
  expect_false(empty_id %in% as.character(mt_track_id(actual)))
  expect_gt(nrow(actual), 0)
})

test_that("projected input keeps its projection and gives the same speeds as lat/lon", {
  mollweide <- sf::st_transform(test_data, "+proj=moll")
  latlon <- suppressWarnings(rFunction(data = test_data, retdata = "all", speed_calc = "yes"))
  actual <- suppressWarnings(rFunction(data = mollweide, retdata = "all", speed_calc = "yes"))
  expect_equal(sf::st_crs(actual), sf::st_crs(mollweide))
  expect_equal(actual$calculated_ground_speed, latlon$calculated_ground_speed)
})

test_that("invalid settings are rejected", {
  expect_error(rFunction(data = test_data, retdata = "some", speed_calc = "yes"))
  expect_error(rFunction(data = test_data, retdata = "all", speed_calc = "maybe"))
})
