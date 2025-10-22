#!/bin/bash

# Prompt for  users

read -p "Enter the GitHub repository url:" GIT_REPO
read -p "Enter the Personal Access Token (PAT):" PAT
read -p "Enter the branch [default:main]" BRANCH
BRANCH=${BRANCH:-main}

# Remote server ssh details
read -p "Enter the username - ssh connection: " SSH_USERNAME
read -p "Enter server IP address: " SERVER_IP
read -p "Enter ssh key path: " KEY_PATH
read -p "Enter Application internal port (e.g 3000): " APP_PORT

# Function to ensure input isn't empty
validate_input() {
 if [[ -z "$2" ]]: then
    echo "$1 cannot be left empty. Please provide the valid input "
 fi
}

# Validate all the required inputs
validate_input "Git Repository URL" "$GIT_REPO"
validate_input "Personal Access Token" "$PAT"
validate_input "ssh username " "$SSH_USERNAME"
validate_input "Server IP address" "$SERVER_IP"
validate_input "ssh Key path" "$KEY_PATH"
validate_input "Application internal port" "$APP_PORT"


# Cloning Repository
echo " Cloning Repository ....."

REPO_NAME=$(basename -s .git "GIT_REPO")

# iF IT ALREADY EXISTS, PULL THE LATEST CHANGES INSTEAD
if [ -d "$REPO_NAME" ]; then
    echo "Repository already exist"
    cd "$REPO_NAME"
    git pull
else
# Clone the repository
GIT_URL_WITH_TOKEN=$(echo "$GIT_REPO" | sed "s#https://#https://$PAT@#")
git clone -b "$GIT_URL_WITH_TOKEN"
cd "$REPO_NAME"
fi

print_success " Repository cloned successfully! "


# VALIDATE DOCKER FILE
print_info "Checking for Dockerfile or docker-compose.yaml"

if [[ -f "Dockerfile" || -f "docker-compose.yaml" ]]; then
    echo " Docker Configuration found "
else
    echo " No Docker configuration found "
    exit 1
fi

# SSH connection
echo "Testing ssh connection into remote server "
ssh -i "$KEY_PATH" -o BatchMode=yes -o ConnectTimeout=5 "$SSH_USERNAME@$SERVER_IP" "echo SSH connection successful!" || {
  print_error " SSH connection failed. Check your credentials and try again"
  exit 1
}

print_success "SSH connection successful"

# Setting Remote environment
print_info "Setting up remote environmet..."
ssh -i "$KEY_PATH" "$SSH_USERNAME@$SERVER_IP" bash <<EOF
  set -e
  echo "Updating system packages..."
   sudo apt update -y
  if ! command -v docker &> /dev/null; then
    echo "Initializing Docker, docker-compose and Nginx "
    sudo apt install -y docker.io docker-compose nginx
  else
    echo "Docker is already installed"
  fi

  echo "Adding user to Docker group..."
  sudo usermod -aG docker \$USER

  echo "Enabling and starting Docker & Nginx services....."
  sudo systemctl enable docker
  sudo systemctl start docker
  sudo systemctl enable nginx
  sudo systemctl start nginx

  echo " Checking installed version "
  docker --version
  docker-compose --version
  nginx -v
EOF

print_success "Remote environment setup completed!"

#Deploy app
print_info "Transferring files to remote server ...."
scp -i "$KEY_PATH" -r . "$SSH_USERNAME@$SERVER_IP:/home/$USER/$REP0_NAME"

print_info "Deploying dockerized application on remote server...."

ssh -i "$KEY_PATH" "$SSH_USERNAME@$SERVER_IP" bash <<EOF
  set -e
  cd "$REPO_NAME"

  echo "Building docker Containers...."
  if [[ -f "docker-compose.yml" ]]; then
    sudo docker-compose down || true
    sudo docker-compose up -d --build
  else
    sudo docker build -t ${REPO_NAME,,}:latest .
    sudo docker rm -f ${REPO_NAME,,} || true
    sudo docker run -d  -p $APP_PORT:$APP_PORT --name ${REPO_NAME,,} ${REPO_NAME,,}:latest
  fi

  echo "Validating running containers ....."
  sudo docker ps
EOF
print_success "Dockerized application deployed successfully"

#NGINX CONFIGURATION
print_info "Configuring Nginx as reverse proxy ...."
ssh -i "$KEY_PATH" "$SSH_USERNAME@SERVER_IP" bash <<EOF
  set -e

  NGINX_CONF="/etc/nginx/sites-available/$REPO_NAME"
  echo "Creating Nginx configuration...."
  sudo bash -c "cat > '\$NGINX_CONF' <<EOL
server{
    listen 80;
    server_name _;
    location / {
        proxy_pass http://localhost:$APP_PORT;
        proxy_set_header Host \$hsot;
        proxy_set_header X-Real-IP \$remote_addr;
    }
}
EOL'
  sudo ln -sf \$NGINX_CONF /etc/nginx/sites-enabled/
  sudo nginx -t
  sudo systemctl reload nginx
EOF
print_success "Nginx configured successfully"


# Validation
print_info "Validating Deployment "
ssh -i "$KEY_PATH" "$SSH_USERNAME@$SERVER_IP" "curl -I http://localhost" || {
  print_error "Application not reachable on server. Check logs!"
  exit 1
}
print_success "Deployment completed successfully"
echo "Access your app via http://$SERVER_IP"
