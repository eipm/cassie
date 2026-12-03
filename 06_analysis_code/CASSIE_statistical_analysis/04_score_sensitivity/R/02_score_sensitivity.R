# CASSIE Weight invariant item bootstrap and language multiplicity sensitivity.
# Status: Decimal clinical contrasts superseded by exact tie results.

args <- commandArgs(trailingOnly = TRUE)

out <- if (length(args)) args[1] else "04_score_sensitivity/results"

module_root <- dirname(normalizePath(out, mustWork = FALSE))

data_dir <- file.path(module_root, "data")

dir.create(out, recursive = TRUE, showWarnings = FALSE)

d <- read.csv(file.path(out, "weight_sensitivity_100_scores.csv"))

conds <- c("No Scaffold", "Basic Prompt", "Advanced System Prompt", "Advanced System Prompt + MCP", "Advanced System Prompt + RAG")

exact_signed_rank <- function(d, tol = 1e-10) {
    d[abs(d) < tol] <- 0
    nz <- d[d != 0]
    if (!length(nz)) 
        return(c(p = 1, r = 0, n_nonzero = 0, Wplus = 0))
    ranks <- rank(abs(nz), ties.method = "average")
    sr <- as.integer(round(2 * ranks))
    total <- sum(sr)
    obs <- sum(sr[nz > 0])
    ways <- numeric(total + 1L)
    ways[1] <- 1
    current <- 0L
    for (r in sr) {
        old <- ways
        ways[(r + 1L):(current + r + 1L)] <- ways[(r + 1L):(current + r + 1L)] + old[1:(current + 1L)]
        current <- current + r
    }
    p <- sum(ways[abs(0:total - total/2) >= abs(obs - total/2) - 1e-12])/2^length(nz)
    c(p = min(1, p), r = 2 * obs/total - 1, n_nonzero = length(nz), Wplus = obs/2)
}

friedman_mc <- function(m, B = 100000L, seed = 20261118L) {
    n <- nrow(m)
    k <- ncol(m)
    r <- t(apply(m, 1, rank, ties.method = "average"))
    tied <- sum(apply(m, 1, function(z) sum(table(z)^3 - table(z))))
    corr <- 1 - tied/(n * (k^3 - k))
    stat <- function(s) (12/(n * k * (k + 1)) * sum(s^2) - 3 * n * (k + 1))/corr
    obs <- stat(colSums(r))
    set.seed(seed)
    exceed <- 0L
    for (b in seq_len(B)) {
        s <- numeric(k)
        for (i in seq_len(n)) s <- s + sample(r[i, ], replace = FALSE)
        if (stat(s) >= obs - 1e-10) 
            exceed <- exceed + 1L
    }
    c(statistic = obs, permutation_p = (exceed + 1)/(B + 1), Kendall_W = obs/(n * (k - 1)), B = B, seed = seed)
}

results <- list()

summ <- list()

omni <- list()

scorewide <- list()

for (coln in c("weighted_100", "RAweighted_100")) {
    m <- sapply(conds, function(c) d[d$condition == c, ][order(d[d$condition == c, "vignette"]), coln])
    rownames(m) <- sort(unique(d$vignette))
    summ[[coln]] <- data.frame(scheme = coln, condition = conds, n = nrow(m), mean = colMeans(m), sd = apply(m, 
        2, sd))
    if (coln == "RAweighted_100") 
        omni[[coln]] <- data.frame(scheme = coln, t(friedman_mc(m)))
    tmp <- list()
    i <- 0
    for (ct in conds[1:2]) for (a in conds[3:5]) {
        i <- i + 1
        v <- m[, a] - m[, ct]
        z <- exact_signed_rank(v)
        tmp[[i]] <- data.frame(scheme = coln, advanced = a, control = ct, mean_difference = mean(v), 
            n = length(v), n_nonzero = z["n_nonzero"], p = z["p"], rank_biserial = z["r"])
    }
    tmp <- do.call(rbind, tmp)
    tmp$holm_p <- p.adjust(tmp$p, "holm")
    results[[coln]] <- tmp
}

write.csv(do.call(rbind, summ), file.path(out, "weight_sensitivity_descriptives.csv"), row.names = FALSE)

write.csv(do.call(rbind, results), file.path(out, "legacy_decimal_contrasts.csv"), row.names = FALSE)

write.csv(do.call(rbind, omni), file.path(out, "weight_sensitivity_omnibus.csv"), row.names = FALSE)

m <- sapply(conds, function(c) d[d$condition == c, ][order(d[d$condition == c, "vignette"]), "weighted_100"])

set.seed(4628459L)

idx <- matrix(sample.int(20L, 1000000L, replace = TRUE), nrow = 20L)

ci <- list()

i <- 0

for (ct in conds[1:2]) for (a in conds[3:5]) {
    i <- i + 1
    v <- m[, a] - m[, ct]
    q <- quantile(colMeans(matrix(v[idx], nrow = 20L)), c(0.025, 0.975))
    ci[[i]] <- data.frame(advanced = a, control = ct, mean_difference = mean(v), ci_low = q[1], ci_high = q[2], 
        n = 20, B = 50000, seed = 4628459)
}

write.csv(do.call(rbind, ci), file.path(out, "mean_difference_CIs.csv"), row.names = FALSE)

x <- read.csv(file.path(data_dir, "inputs", "weighted_scores_long.csv"))

x$variable_only <- (x$weighted_100 - 100 * 45/94) * 94/49

write.csv(x[c("vignette", "condition", "weighted_100", "variable_only")], file.path(out, "invariant_item_sensitivity.csv"), 
    row.names = FALSE)

f <- file.path(data_dir, "inputs", "nlp")

retained <- c("fkgl", "smog", "gpt2_perplexity", "word_count", "mtld")

l <- read.csv(file.path(f, "nlp_prespecified_advanced_vs_control.csv"))

l <- l[l$metric %in% retained, ]

stopifnot(nrow(l) == 30)

l$p_holm_30 <- p.adjust(l$p, "holm")

write.csv(l, file.path(out, "linguistic_30_contrasts.csv"), row.names = FALSE)

o <- read.csv(file.path(f, "nlp_omnibus_tests.csv"))

o <- o[o$metric %in% retained, ]

o$p_holm_5 <- p.adjust(o$p, "holm")

write.csv(o, file.path(out, "linguistic_5_omnibus.csv"), row.names = FALSE)

l <- read.csv(file.path(f, "nlp_all_pairwise_comparisons.csv"))

l <- l[l$metric %in% retained, ]

l$p_holm_50 <- p.adjust(l$p, "holm")

write.csv(l, file.path(out, "linguistic_all_50_exploratory.csv"), row.names = FALSE)

print(do.call(rbind, summ))

print(do.call(rbind, results))

print(do.call(rbind, omni))

print(do.call(rbind, ci))
