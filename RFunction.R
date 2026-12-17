library(sf)
library(move2)
library(multimode)
library(units)

# minimum number of non-NA ground speed values a track needs for the bimodal fit
MIN_SPEEDS <- 30

# numeric values of a speed column, whether or not it carries units
as_speed_num <- function(x) {
  if (inherits(x, "units")) units::drop_units(x) else as.numeric(x)
}

rFunction <- function(data, retdata=c("all", "flight"), speed_calc= c("yes", "no"))
{
  retdata <- match.arg(retdata)
  speed_calc <- match.arg(speed_calc)

  if ("ground_speed" %in% names(data)) {
    gs_col <- "ground_speed"
  } else if ("ground.speed" %in% names(data)) {
    gs_col <- "ground.speed"
  } else {
    if (speed_calc == "yes"){
      # calculate on non-empty locations ordered by track and time, in lat/lon so distances
      # are geodesic, then write the values back so the output keeps all rows, their
      # original order and the original projection
      idx <- which(!sf::st_is_empty(data))
      sub <- sf::st_transform(data[idx, ], 4326)
      ord <- order(mt_track_id(sub), mt_time(sub))
      sub <- sub[ord, ]
      speed <- units::set_units(mt_speed(sub), m / s)
      calc <- rep(NA_real_, nrow(data))
      calc[idx[ord]] <- units::drop_units(speed)
      data$calculated_ground_speed <- units::set_units(calc, m / s)
      gs_col <- "calculated_ground_speed"
      logger.info("Ground speed was not found in the data and was calculated with move2::mt_speed() as 'calculated_ground_speed' (m/s).")
    } else {
      logger.info("Your data do not contain the attribute ground speed. Without this data, flight behaviour cannot be properly extracted and flight speed not estimated in this App. The input data set is returned.")
      return(data)
    }
  }

  data.split <- split(data, mt_track_id(data), drop = TRUE)
  ids <- names(data.split)

  speed_unit <- if (inherits(data[[gs_col]], "units")) as.character(units(data[[gs_col]])) else "unit unknown"
  speed_xlab <- paste0("ground speed (", speed_unit, ")")

  # locmodes() warns on every fit that artificial modes may appear in the tails; this is a
  # general property of the method, not a sign of a bad fit, so it is reported once per run
  tail_warning <- new.env()
  tail_warning$seen <- FALSE

  pdf(appArtifactPath("Modes_Histogrammes.pdf"),width=12,height=8)

  flightmodes <- lapply(seq_along(data.split), function(i) {
    datai <- data.split[[i]]
    id <- ids[[i]]

    gspeed <- as_speed_num(datai[[gs_col]])
    gspeed <- gspeed[!is.na(gspeed)]

    fail <- function(msg) {
      logger.info(paste0("Track ", id, ": ", msg, " Modes are set to NA."))
      plot.new()
      title(main = paste0("Track: ", id))
      text(0.5, 0.5, msg)
      rep(NA_real_, 5)
    }

    if (length(gspeed) < MIN_SPEEDS) {
      return(fail(paste0("only ", length(gspeed), " ground speed values (at least ", MIN_SPEEDS, " needed).")))
    }

    # exclude upper outliers (0.999 quantile) from the fit and the flight speed summary
    speed_q999 <- quantile(gspeed, probs=0.999)
    gspeed <- gspeed[gspeed < speed_q999]

    tryCatch({
      modes <- withCallingHandlers(
        locmodes(gspeed,mod0=2),
        warning = function(w) {
          if (grepl("artificial modes", conditionMessage(w))) {
            tail_warning$seen <- TRUE
          } else {
            logger.warn(paste0("Track ", id, ": ", conditionMessage(w)))
          }
          invokeRestart("muffleWarning")
        })

      # histogram first, scaled so the highest bar and the fitted density both fit,
      # then the fitted density with modes and antimode on top
      h <- hist(gspeed, breaks=100, plot=FALSE)
      ymax <- max(h$density, modes$cbw$fny, na.rm=TRUE)
      plot(h, freq=FALSE, col=rgb(0,0,1,0.25), border=NA, ylim=c(0, ymax*1.05),
           xlab=speed_xlab, main=paste0("Track: ", id))
      plot(modes, addplot=TRUE)

      antimode <- modes$locations[2]

      # flight speed summary from the speeds used in the fit (upper 0.1% outliers excluded)
      above <- gspeed[gspeed > antimode]
      mean_above <- if (length(above) > 0) mean(above) else NA_real_
      sd_above   <- if (length(above) > 1) sd(above)   else NA_real_
      c(modes$locations[1:3], mean_above, sd_above)
    }, error = function(e) fail(paste0("bimodal fit failed (", conditionMessage(e), ").")))
  })

  dev.off()

  if (tail_warning$seen) {
    logger.info("Note from multimode::locmodes(): if the speed distribution has unbounded support, artificial modes may be created in the tails. Check the histograms in Modes_Histogrammes.pdf before using the antimodes.")
  }

  modes_table <- as.data.frame(do.call("rbind", flightmodes))
  names(modes_table) <- c("mode1","antimode","mode2","mean.above.antimode","sd.above.antimode")

  modes_table <- data.frame(trackID = ids, modes_table)

  # summary across tracks: mean, sd and median (the median is robust to single poorly fitted tracks)
  across_tracks <- sapply(modes_table[, -1], function(x) {
    c(mean(x, na.rm=TRUE), sd(x, na.rm=TRUE), median(x, na.rm=TRUE))
  })
  modes_table <- rbind(modes_table, data.frame(trackID = c("mean","sd","median"), across_tracks, row.names = NULL))

  write.csv(modes_table, file = appArtifactPath("groundspeed_modes.csv"), row.names = FALSE)

  # return all data or only flight locations?
  if (retdata=="flight")
  {
    flight_data <- lapply(seq_along(data.split), function(i) {
      datai <- data.split[[i]]
      id <- ids[[i]]
      antimode <- modes_table$antimode[modes_table$trackID == id]
      # tracks without an estimated antimode have no flight threshold and are dropped
      if (length(antimode) != 1 || is.na(antimode)) return(datai[0, ])
      gs_num <- as_speed_num(datai[[gs_col]])
      keep <- !is.na(gs_num) & (gs_num > antimode)
      datai[keep, , drop = FALSE]
    })

    flight_data.nozero <- flight_data[vapply(flight_data, nrow, integer(1)) > 0]

    # bind back together
    if (length(flight_data.nozero) == 0) {
      result <- data[0, ]
    } else {
      result <- do.call(rbind, flight_data.nozero)
    }

    n_noanti <- sum(is.na(modes_table$antimode[modes_table$trackID %in% ids]))
    if (n_noanti > 0) logger.info(paste(n_noanti, "track(s) without an estimated antimode were excluded from the flight data."))
    logger.info(paste("You selected retdata='flight'. New dataset contains",nrow(result), "flight locations out of", nrow(data), "total locations." ))

  } else {
    result <- data
  }

  return(result)
}
