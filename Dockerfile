# The base image is built with the create-builder-image.sh script.
ARG BASE_IMAGE=containers.renci.org/helxplatform/rstudio-base:focal-amd64
FROM $BASE_IMAGE as builder

# Install a nodejs version that is newer than the one included in LTS version of Ubuntu.
# https://github.com/nodesource/distributions
RUN apt-get update && apt-get install -y ca-certificates curl gnupg && \
    mkdir -p /etc/apt/keyrings && \
    curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key | gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg && \
    echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_20.x nodistro main" > /etc/apt/sources.list.d/nodesource.list && \
    apt-get update && apt-get install nodejs -y

ENV RSTUDIO_SRC_DIR="/usr/local/src/rstudio"
COPY rstudio-src $RSTUDIO_SRC_DIR

ENV RSTUDIO_BUILD_DIR="$RSTUDIO_SRC_DIR/build"
WORKDIR $RSTUDIO_BUILD_DIR
RUN cmake .. -DRSTUDIO_TARGET=Server -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr/local/lib/rstudio-server && \
    make install

# Drop build layer and copy the rstudio-server installed files to another
# layer.
FROM ubuntu:focal as base

COPY --from=builder /usr/local/lib/rstudio-server /usr/local/lib/rstudio-server

ARG END_USER_USERNAME=helx
ARG END_USER_ID=1000
ARG END_USER_GROUP_ID=0

# Instructions from https://posit.co/download/rstudio-server/.

# Add CRAN package repository for R packages.
RUN apt-get update && \
  apt-get install -y --no-install-recommends software-properties-common dirmngr wget && \
  wget -qO- https://cloud.r-project.org/bin/linux/ubuntu/marutter_pubkey.asc | tee -a /etc/apt/trusted.gpg.d/cran_ubuntu_key.asc && \
  add-apt-repository "deb https://cloud.r-project.org/bin/linux/ubuntu $(lsb_release -cs)-cran40/"

# Upgrade packages. Install R, vim, sudo (for rstudio build), and nginx, which
# fronts rserver (see root/etc/nginx/rstudio/nginx.conf).
RUN apt-get upgrade -y && \
    apt-get install -y --no-install-recommends r-base && \
    apt-get install -y curl vim sudo nginx-light

# Distrust the roots that chain to the compromised eMudhra intermediates.
# Focal's ca-certificates fix (USN-8944-2) is ESM-only. Quarto's launcher also
# trusts Deno's bundled Mozilla roots, which include them.
RUN sed -i -E 's#^(mozilla/(emSign_ECC_Root_CA_-_G3|Comodo_AAA_Services_root)\.crt)$#!\1#' \
      /etc/ca-certificates.conf && \
    update-ca-certificates --fresh && \
    subjects="$(openssl crl2pkcs7 -nocrl -certfile /etc/ssl/certs/ca-certificates.crt | \
                openssl pkcs7 -print_certs -noout)" && \
    ! echo "$subjects" | grep -E 'CN = (emSign ECC Root CA - G3|AAA Certificate Services)$' && \
    sed -i 's/^export DENO_TLS_CA_STORE=system,mozilla$/export DENO_TLS_CA_STORE=system/' \
      /usr/local/lib/rstudio-server/bin/quarto/bin/quarto && \
    grep -q '^export DENO_TLS_CA_STORE=system$' \
      /usr/local/lib/rstudio-server/bin/quarto/bin/quarto

# Install rstudio-server package dependencies.  Package list taken from
# "Depends" section in output of the dpkg command.
#   dpkg -I rstudio-server-2023.03.0-386-amd64.deb
# Can use the next few commands to get the dependencies.
# DEB_FILE=rstudio-server-2023.03.0-386-amd64.deb
# DEB_URL="https://download2.rstudio.org/server/jammy/amd64/$DEB_FILE"
# wget $DEB_URL
# docker run --rm -it -v ".:/local" rstudio:jammy-amd64 /local/scripts/get-dependencies.sh /local/$DEB_FILE
RUN apt-get install -y libc6 libclang-dev libpq5 libsqlite3-0 libssl-dev \
    lsb-release psmisc sudo

# Copy R scripts to install R packages.
COPY root/root/install-r-package.R root/root/install-bioc-package.R /root/

# Install extra packages for ORDR-D.
# r-project packages available:
#      https://cloud.r-project.org/web/packages/available_packages_by_name.html
# Install some debian packages needed for the requested R packages.
# Packages needed for each R package (not complete):
#   tidyverse: libfribidi-dev libfreetype6-dev libharfbuzz-dev libpng-dev
#              libtiff5-dev libjpeg-dev
RUN DEBIAN_FRONTEND=noninteractive \
      apt-get install -y r-base-dev cmake curl libcurl4-openssl-dev \
      libfontconfig1-dev libfribidi-dev libfreetype6-dev libharfbuzz-dev \
      libjpeg-dev libnss-ldapd libpng-dev libpq-dev libssl-dev libtiff5-dev \
      libxml2-dev unixodbc-dev libuv1-dev libwebp-dev git

# Use a small script that will try to install a package and returns an error
# if not found after the install function is run.
RUN Rscript /root/install-r-package.R 'benchmarkme' \
  && Rscript /root/install-r-package.R 'caret' \
  && Rscript /root/install-r-package.R 'data.table' \
  && Rscript /root/install-r-package.R 'DBI' \
  && Rscript /root/install-r-package.R 'e1071' \
  && Rscript /root/install-r-package.R 'mice' \
  && Rscript /root/install-r-package.R 'mlbench' \
  && Rscript /root/install-r-package.R 'odbc' \
  && Rscript /root/install-r-package.R 'randomForest' \
  && Rscript /root/install-r-package.R 'RPostgres' \
  && Rscript /root/install-r-package.R 'RPostgreSQL' \
  && Rscript /root/install-r-package.R 'tableone' \
  && Rscript /root/install-r-package.R 'tidyverse' \
  && Rscript /root/install-r-package.R 'xgboost' \
  && Rscript /root/install-r-package.R 'BiocManager' \
  && Rscript /root/install-r-package.R 'circlize' \
  && Rscript /root/install-r-package.R 'cluster' \
  && Rscript /root/install-r-package.R 'DescTools' \
  && Rscript /root/install-r-package.R 'ggalluvial' \
  && Rscript /root/install-r-package.R 'hdnom' \
  && Rscript /root/install-r-package.R 'patchwork' \
  && Rscript /root/install-r-package.R 'readxl' \
  && Rscript /root/install-r-package.R 'rms' \
  && Rscript /root/install-r-package.R 'survival' \
  && Rscript /root/install-r-package.R 'survminer' \
  && Rscript /root/install-bioc-package.R 'ComplexHeatmap'

# Copy files used for rstudio configuration and starting rstudio-server.
COPY root /

# nginx runs as the unprivileged user and opens its compiled-in error log
# before reading its config (which then logs to stderr).
RUN touch /var/log/nginx/error.log && \
    chgrp $END_USER_GROUP_ID /var/log/nginx/error.log && \
    chmod g+w /var/log/nginx/error.log && \
    echo 'source("/etc/R/rstudio-hardening.R")' >> /etc/R/Rprofile.site

# Create rstudio-server user and modify file/directory permissions.
RUN useradd --uid $END_USER_ID --gid $END_USER_GROUP_ID -m $END_USER_USERNAME \
            -s /bin/bash && \
    # UNCDSR-182: pristine, never-mounted-over backups that start.sh/
    # start-last.sh re-seed their writable (emptyDir-backed) counterparts
    # from on every boot, since those paths need to be rewritten per-pod
    # (the real username, the real rserver port/base-path) but the root
    # filesystem is now read-only.
    cp /etc/passwd /etc/passwd.default && \
    mkdir -p /var/log/rstudio/rstudio-server && \
    chgrp -R $END_USER_GROUP_ID /var/log/rstudio/rstudio-server && \
    chmod -R g+rwx /var/log/rstudio/rstudio-server && \
    mkdir -p /var/lib/rstudio-server && \
    chgrp -R $END_USER_GROUP_ID /var/lib/rstudio-server && \
    chmod -R g+rwx /var/lib/rstudio-server && \
    mkdir -p /var/run/rstudio-server && \
    chgrp -R $END_USER_GROUP_ID /var/run/rstudio-server && \
    chmod 777 /var/run/rstudio-server && \
    chmod +t /var/run/rstudio-server && \
    chmod g+w /etc/passwd && \
    chmod 775 /home && \
    chmod 775 /home/$END_USER_USERNAME && \
    chgrp -R $END_USER_GROUP_ID /etc/rstudio && \
    chmod -R g+rwx /etc/rstudio && \
    cp -a /etc/rstudio /etc/rstudio-defaults && \
    ln -s /usr/local/lib/rstudio-server/extras/init.d/debian/rstudio-server /rstudio-server

WORKDIR /
USER $END_USER_USERNAME
CMD /start.sh
