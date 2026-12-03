# CASSIE Exact integer unit Wilcoxon contrasts and effect intervals.
# Status: Corrected clinical composite contrasts.

args <- commandArgs(trailingOnly = TRUE)

out <- if (length(args)) args[1] else "04_score_sensitivity/results"

module_root <- dirname(normalizePath(out, mustWork = FALSE))

data_dir <- file.path(module_root, "data")

dir.create(out, recursive = TRUE, showWarnings = FALSE)

d <- read.csv(file.path(out, "archived_LLM_item_scores.csv"))

w <- read.csv(file.path(data_dir, "inputs", "specialist_weights_and_validation.csv"))

cw <- read.csv(file.path(data_dir, "RA_criterion_weights.csv"))

cw <- cw[match(w$criterion, cw$criterion), ]

conds <- c("No Scaffold", "Basic Prompt", "Advanced System Prompt", "Advanced System Prompt + MCP", "Advanced System Prompt + RAG")

exact_sr <- function(v) {
    v <- v[v != 0]
    if (!length(v)) 
        return(c(p = 1, r = 0, n_nonzero = 0, Wplus = 0))
    q <- rank(abs(v), ties.method = "average")
    sr <- as.integer(2 * q)
    total <- sum(sr)
    obs <- sum(sr[v > 0])
    ways <- numeric(total + 1L)
    ways[1] <- 1
    current <- 0L
    for (a in sr) {
        old <- ways
        ways[(a + 1L):(current + a + 1L)] <- ways[(a + 1L):(current + a + 1L)] + old[1:(current + 1L)]
        current <- current + a
    }
    p <- sum(ways[abs(0:total - total/2) >= abs(obs - total/2) - 1e-12])/2^length(v)
    c(p = min(1, p), r = 2 * obs/total - 1, n_nonzero = length(v), Wplus = obs/2)
}

rbboot <- function(v, seed) {
    set.seed(seed)
    r <- replicate(20000, {
        z <- sample(v, length(v), replace = TRUE)
        z <- z[z != 0]
        if (!length(z)) 
            0
        else {
            q <- rank(abs(z), ties.method = "average")
            2 * sum(q[z > 0])/sum(q) - 1
        }
    })
    quantile(r, c(0.025, 0.975), type = 6)
}

sets <- list(original = w$specialist_weight, additional = cw$ra_weight)

allrows <- list()

paired <- list()

iout <- 0

for (nm in names(sets)) {
    ww <- sets[[nm]]
    units <- as.numeric(as.matrix(d[w$criterion]) %*% (6 * ww/w$max_points))
    stopifnot(max(abs(units - round(units))) < 1e-10)
    units <- round(units)
    d$units <- units
    sc <- 100 * units/(6 * sum(ww))
    m <- sapply(conds, function(c) d[d$condition == c, ][order(d[d$condition == c, "vignette"]), "units"])
    rownames(m) <- sort(unique(d$vignette))
    rows <- list()
    k <- 0
    for (a in 1:4) for (b in (a + 1):5) {
        k <- k + 1
        delta <- m[, b] - m[, a]
        z <- exact_sr(delta)
        q <- rbboot(delta, 20260910L + k)
        rows[[k]] <- data.frame(weight_scheme = nm, contrast_id = k, first = conds[a], second = conds[b], 
            direction = paste(conds[b], "minus", conds[a]), advanced_vs_control = (a <= 2 && b >= 3), 
            mean_difference = mean(delta) * 100/(6 * sum(ww)), raw_p = z["p"], rank_biserial = z["r"], 
            rb_ci_low = q[1], rb_ci_high = q[2], nonzero = z["n_nonzero"], Wplus = z["Wplus"])
    }
    rr <- do.call(rbind, rows)
    rr$holm_all10 <- p.adjust(rr$raw_p, "holm")
    rr$holm_primary6 <- NA
    rr$holm_primary6[rr$advanced_vs_control] <- p.adjust(rr$raw_p[rr$advanced_vs_control], "holm")
    iout <- iout + 1
    allrows[[iout]] <- rr
    paired[[nm]] <- data.frame(weight_scheme = nm, vignette = d$vignette, condition = d$condition, exact_units = units, 
        score_100 = sc)
}

all <- do.call(rbind, allrows)

write.csv(all, file.path(out, "composite_contrasts_tie_corrected.csv"), row.names = FALSE)

write.csv(do.call(rbind, paired), file.path(out, "composite_exact_units.csv"), row.names = FALSE)

print(all[all$advanced_vs_control, c("weight_scheme", "direction", "raw_p", "holm_primary6", "rank_biserial", 
    "rb_ci_low", "rb_ci_high")], row.names = FALSE)

u <- subset(do.call(rbind, paired), weight_scheme == "original")

m <- sapply(conds, function(c) u[u$condition == c, ][order(u[u$condition == c, "vignette"]), "exact_units"])

v <- m[, 5] - m[, 1]

q <- rank(abs(v[v != 0]), ties.method = "average")

obs <- sum(q[v[v != 0] > 0])

ss <- 0

for (a in q) ss <- c(ss, ss + a)

p <- mean(abs(ss - sum(q)/2) >= abs(obs - sum(q)/2) - 1e-12)

stopifnot(abs(p - subset(all, weight_scheme == "original" & first == conds[1] & second == conds[5])$raw_p) < 
    1e-12)

cat("Exhaustive 2^19 sign enumeration agrees\n")
