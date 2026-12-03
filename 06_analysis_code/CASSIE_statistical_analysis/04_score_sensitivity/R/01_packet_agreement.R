# CASSIE Earlier single clinician packet agreement and archived item reconstruction.
# Status: Earlier single clinician assessment and shared functions.

args <- commandArgs(trailingOnly = TRUE)

out <- if (length(args)) args[1] else "04_score_sensitivity/results"

module_root <- dirname(normalizePath(out, mustWork = FALSE))

data_dir <- file.path(module_root, "data")

dir.create(out, recursive = TRUE, showWarnings = FALSE)

weights <- read.csv(file.path(data_dir, "inputs", "specialist_weights_and_validation.csv"))

judge <- read.csv(file.path(data_dir, "inputs", "weighted_scores_long.csv"))

ra <- read.csv(file.path(data_dir, "RA_transcribed_ratings.csv"))

key <- read.csv(file.path(data_dir, "sample_key.csv"))

cw <- read.csv(file.path(data_dir, "RA_criterion_weights.csv"))

criteria <- weights$criterion

for (j in seq_along(criteria)) {
    c <- criteria[j]
    v <- judge[[paste0(c, "_weighted_contribution")]] * 94 * weights$max_points[j]/(100 * weights$specialist_weight[j])
    stopifnot(max(abs(v - round(v))) < 1e-10)
    judge[[c]] <- as.integer(round(v))
}

stopifnot(max(abs(as.matrix(judge[criteria]) %*% (weights$specialist_weight/weights$max_points) * 100/94 - 
    judge$weighted_100)) < 1e-08)

write.csv(judge[c("vignette", "condition", criteria)], file.path(out, "archived_LLM_item_scores.csv"), 
    row.names = FALSE)

arm_lookup <- c(Advanced = "Advanced System Prompt", Basic = "Basic Prompt", NoScaffold = "No Scaffold", 
    MCP = "Advanced System Prompt + MCP", RAG = "Advanced System Prompt + RAG")

key$condition <- unname(arm_lookup[sub(".*_(Advanced|Basic|NoScaffold|MCP|RAG)[.]md[.]docx$", "\\1", 
    key$file)])

stopifnot(!anyNA(key$condition), all(as.logical(key$exact_normalized_match)))

write.csv(key, file.path(out, "sample_key.csv"), row.names = FALSE)

ra_wide <- reshape(ra[c("sample", "criterion", "score")], idvar = "sample", timevar = "criterion", direction = "wide")

names(ra_wide) <- sub("^score[.]", "", names(ra_wide))

x <- merge(key, ra_wide, by = "sample")

x <- x[order(x$sample), ]

y <- judge[match(paste(x$vignette, x$condition), paste(judge$vignette, judge$condition)), ]

stopifnot(!anyNA(y))

rat <- do.call(rbind, lapply(seq_len(nrow(x)), function(i) data.frame(sample = x$sample[i], vignette = x$vignette[i], 
    condition = x$condition[i], criterion = criteria, maximum = weights$max_points, ra_score = as.integer(x[i, 
        criteria]), llm_score = as.integer(y[i, criteria]))))

write.csv(rat, file.path(out, "matched_item_ratings.csv"), row.names = FALSE)

kappa <- function(a, b, m, type = "linear") {
    tab <- table(factor(a, levels = 0:m), factor(b, levels = 0:m))
    pp <- tab/sum(tab)
    ee <- outer(rowSums(pp), colSums(pp))
    dd <- abs(outer(0:m, 0:m, "-"))
    if (m == 1L) 
        ww <- 1 * (dd == 0)
    else if (type == "linear") 
        ww <- 1 - dd/m
    else ww <- 1 - (dd/m)^2
    po <- sum(ww * pp)
    pe <- sum(ww * ee)
    if (abs(1 - pe) < 1e-12) 
        return(NA_real_)
    (po - pe)/(1 - pe)
}

agreement <- do.call(rbind, lapply(seq_along(criteria), function(j) {
    c <- criteria[j]
    a <- x[[c]]
    b <- y[[c]]
    data.frame(criterion = c, max_points = weights$max_points[j], n = length(a), exact_n = sum(a == b), 
        exact_percent = 100 * mean(a == b), ra_lower_n = sum(a < b), ra_higher_n = sum(a > b), kappa_type = ifelse(weights$max_points[j] == 
            1, "unweighted", "linear weighted"), kappa = kappa(a, b, weights$max_points[j]), quadratic_kappa = if (weights$max_points[j] > 
            1) 
            kappa(a, b, weights$max_points[j], "quadratic")
        else NA, ra_values = paste(a, collapse = ";"), llm_values = paste(b, collapse = ";"))
}))

write.csv(agreement, file.path(out, "item_agreement.csv"), row.names = FALSE)

score <- function(d, w) as.numeric(as.matrix(d[criteria]) %*% (w/weights$max_points) * 100/sum(w))

cw <- cw[match(criteria, cw$criterion), ]

stopifnot(identical(cw$criterion, criteria))

comp <- data.frame(sample = x$sample, vignette = x$vignette, condition = x$condition, ra_raw = rowSums(x[criteria]), 
    llm_raw = rowSums(y[criteria]), ra_RJweights = score(x, weights$specialist_weight), llm_RJweights = score(y, 
        weights$specialist_weight), ra_RAweights = score(x, cw$ra_weight), llm_RAweights = score(y, cw$ra_weight))

comp$difference_RA_minus_LLM <- comp$ra_RJweights - comp$llm_RJweights

write.csv(comp, file.path(out, "composite_rater_scores.csv"), row.names = FALSE)

iccA1 <- function(z, conf = TRUE) {
    z <- as.matrix(z)
    n <- nrow(z)
    k <- ncol(z)
    gm <- mean(z)
    rm <- rowMeans(z)
    cm <- colMeans(z)
    MSR <- k * sum((rm - gm)^2)/(n - 1)
    MSC <- n * sum((cm - gm)^2)/(k - 1)
    MSE <- sum((z - rm - rep(cm, each = n) + gm)^2)/((n - 1) * (k - 1))
    icc <- (MSR - MSE)/(MSR + (k - 1) * MSE + k * (MSC - MSE)/n)
    if (!conf) return(c(icc = icc))
    fj <- MSC/MSE
    vn <- (k - 1) * (n - 1) * (k * icc * fj + n * (1 + (k - 1) * icc) - k * icc)^2
    vd <- (n - 1) * k^2 * icc^2 * fj^2 + (n * (1 + (k - 1) * icc) - k * icc)^2
    v <- vn/vd
    fup <- qf(0.975, n - 1, v)
    flo <- qf(0.975, v, n - 1)
    lo <- n * (MSR - fup * MSE)/(fup * (k * MSC + (k * n - k - n) * MSE) + n * MSR)
    hi <- n * (flo * MSR - MSE)/(k * MSC + (k * n - k - n) * MSE + n * flo * MSR)
    c(icc = icc, nominal_ci_low = lo, nominal_ci_high = hi, MSR = MSR, MSC = MSC, MSE = MSE)
}

ics <- rbind(weighted_all = iccA1(comp[c("ra_RJweights", "llm_RJweights")]), raw_all = iccA1(comp[c("ra_raw", 
    "llm_raw")]), weighted_V05 = iccA1(comp[comp$vignette == "V05", c("ra_RJweights", "llm_RJweights")]), 
    weighted_V15 = iccA1(comp[comp$vignette == "V15", c("ra_RJweights", "llm_RJweights")]))

write.csv(data.frame(analysis = rownames(ics), ics), file.path(out, "ICC_descriptive.csv"), row.names = FALSE)

wc <- data.frame(criterion = criteria, RJ = weights$specialist_weight, RA = cw$ra_weight)

wc$RJ_percent <- 100 * wc$RJ/sum(wc$RJ)

wc$RA_percent <- 100 * wc$RA/sum(wc$RA)

write.csv(wc, file.path(out, "weight_comparison.csv"), row.names = FALSE)

judge$RAweighted_100 <- score(judge, cw$ra_weight)

write.csv(judge[c("vignette", "condition", "weighted_100", "RAweighted_100")], file.path(out, "weight_sensitivity_100_scores.csv"), 
    row.names = FALSE)

summary <- c(paired_item_agreement = sum(rat$ra_score == rat$llm_score), items_total = nrow(rat), binary_agreement = sum(subset(rat, 
    maximum == 1)$ra_score == subset(rat, maximum == 1)$llm_score), ordinal_agreement = sum(subset(rat, 
    maximum > 1)$ra_score == subset(rat, maximum > 1)$llm_score), mean_RA = mean(comp$ra_RJweights), 
    mean_LLM = mean(comp$llm_RJweights), bias_RA_minus_LLM = mean(comp$difference_RA_minus_LLM), mean_absolute_difference = mean(abs(comp$difference_RA_minus_LLM)), 
    weights_same_n = sum(wc$RJ == wc$RA), weights_MAD = mean(abs(wc$RJ - wc$RA)), weights_spearman = cor(wc$RJ, 
        wc$RA, method = "spearman"))

write.csv(data.frame(metric = names(summary), value = as.numeric(summary)), file.path(out, "agreement_summary.csv"), 
    row.names = FALSE)

print(agreement[, 1:9], row.names = FALSE)

print(comp)

print(ics)

print(summary)
