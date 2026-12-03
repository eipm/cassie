# CASSIE Clinician specific weights and mixed weight sensitivity.
# Status: Current matched assessment.

args <- commandArgs(trailingOnly = TRUE)

out <- if (length(args)) args[1] else "03_clinician_agreement/results"

module_root <- dirname(normalizePath(out, mustWork = FALSE))

data_dir <- file.path(module_root, "data")

dir.create(out, recursive = TRUE, showWarnings = FALSE)

source(file.path(module_root, "R", "common_weight_agreement.R"))

rows <- list()

i <- 1

for (rater in c("Rater_A", "Rater_B")) {
    scheme <- if (rater == "Rater_A") 
        "Rater_A"
    else "Rater_B"
    metric <- paste0("weighted_", scheme)
    a <- composites[composites$rater == rater, ]
    b <- composites[composites$rater == "LLM_judge", ]
    for (case in c("All", "V05", "V15")) {
        keep <- if (case == "All") 
            rep(TRUE, nrow(a))
        else a$vignette == case
        x <- a[[metric]][keep]
        y <- b[[metric]][keep]
        rows[[i]] <- data.frame(clinician = rater, weight_scheme = scheme, weight_sum = sum(weight_schemes[[scheme]]), 
            case = case, n = length(x), clinician_mean = mean(x), llm_same_weights_mean = mean(y), bias_clinician_minus_llm = mean(x - 
                y), mean_absolute_difference = mean(abs(x - y)), as.list(iccA1(cbind(x, y))))
        i <- i + 1
    }
}

primary_own <- do.call(rbind, rows)

write.csv(primary_own, file.path(out, "primary_clinician_own_weight_agreement.csv"), row.names = FALSE)

k <- composites[composites$rater == "Rater_A", ]

m <- composites[composites$rater == "Rater_B", ]

l <- composites[composites$rater == "LLM_judge", ]

personal <- data.frame(meta, Rater_A_own = k$weighted_Rater_A, LLM_Rater_A_weights = l$weighted_Rater_A, 
    Rater_B_own = m$weighted_Rater_B, LLM_Rater_B_weights = l$weighted_Rater_B, LLM_original_RJ_weights = l$weighted_RJ_original)

write.csv(personal, file.path(out, "personal_composite_scores.csv"), row.names = FALSE)

combined <- list()

i <- 1

for (rater in c("Rater_A", "Rater_B")) {
    x <- if (rater == "Rater_A") 
        personal$Rater_A_own
    else personal$Rater_B_own
    y <- personal$LLM_original_RJ_weights
    combined[[i]] <- data.frame(comparison = paste0(rater, "_own_vs_archived_LLM_RJ"), estimand = "Rating and weighting differences together", 
        n = 10, first_mean = mean(x), reference_mean = mean(y), bias = mean(x - y), mean_absolute_difference = mean(abs(x - 
            y)), as.list(iccA1(cbind(x, y))))
    i <- i + 1
}

x <- personal$Rater_A_own

y <- personal$Rater_B_own

combined[[i]] <- data.frame(comparison = "Rater_A_own_vs_Rater_B_own", estimand = "Rating and weighting differences together", 
    n = 10, first_mean = mean(x), reference_mean = mean(y), bias = mean(x - y), mean_absolute_difference = mean(abs(x - 
        y)), as.list(iccA1(cbind(x, y))))

write.csv(do.call(rbind, combined), file.path(out, "personal_vs_archived_composite_agreement.csv"), row.names = FALSE)

z <- as.matrix(personal[c("Rater_A_own", "Rater_B_own", "LLM_original_RJ_weights")])

write.csv(data.frame(analysis = "Two personal clinician composites plus original RJ-weighted LLM composite", 
    estimand = "Rating and weighting differences together", n = 10, rater_count = 3, as.list(iccA1(z))), 
    file.path(out, "personal_three_rater_ICC_supplementary.csv"), row.names = FALSE)

print(subset(primary_own, case == "All"), row.names = FALSE)

print(do.call(rbind, combined), row.names = FALSE)
