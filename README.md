# ShopLite - Team CVE Slayers

**Repository:** <https://github.com/smaseesshah/shoplite>

**Live Domain:** <http://cve-slayers.duckdns.org>

## Team Members

* Syed Muhammad Asees Shah
* Taimor Khan
* Asim Amjad

## About the Project

ShopLite is a lightweight, multi-service e-commerce application built for the DevOps Bootcamp. It demonstrates how to run a secure, containerized architecture using Docker. 

The application is split into five distinct containers:
1. **Frontend:** A React UI served by Nginx.
2. **Catalog Service:** A Node.js backend managing products.
3. **Inventory Service:** A Go backend managing stock levels.
4. **Order Service:** A Java (Spring Boot) backend managing customer orders.
5. **Database:** A PostgreSQL database storing all the data.

## Architecture & Security

The core focus of this project is network security through Docker isolation. 

* **Two Networks:** The app uses two isolated networks: `frontend-net` and `backend-net`.
* **Private Database:** The PostgreSQL database lives entirely on the internal `backend-net`. It has no internet access and cannot be reached from the outside world.
* **Proxy Routing:** Only the React Frontend is exposed to the public internet (on Port 80). When a user clicks something, the Frontend securely proxies the request to the hidden backend services.

## How to Run Locally

If you want to run this project on your own machine:

1. Clone this repository to your computer.
2. Copy the `.env.example` file and rename the copy to `.env`.
3. Open your terminal in the project folder and build the images:
   ```bash
   docker build -t shop-frontend:1.0.0 ./frontend
   docker build -t shop-catalog:1.0.0 ./catalog-service
   docker build -t shop-inventory:1.0.0 ./inventory-service
   docker build -t shop-orders:1.0.0 ./order-service
   ```
4. Start the application using the provided script:
   ```bash
   ./scripts/up.sh
   ```
5. To stop the application, run:
   ```bash
   ./scripts/down.sh
   ```

## API example

Place an order with:

```bash
curl -X POST http://localhost/api/orders/orders \
  -H "Content-Type: application/json" \
  -d '{"productId": 1, "quantity": 2}'
```

On Windows Command Prompt, use straight double quotes and escape the quotes
inside the JSON body. For example:

```cmd
curl.exe -X POST http://localhost/api/orders/orders -H "Content-Type: application/json" -d "{\"productId\": 1, \"quantity\": 2}"
```

In PowerShell, use `curl.exe` (rather than the `curl` alias) and single-quote
the JSON body:

```powershell
curl.exe -X POST http://localhost/api/orders/orders -H "Content-Type: application/json" -d '{"productId": 1, "quantity": 2}'
```

Do not use typographic/smart quotes; malformed JSON can cause Tomcat to return
`400 Bad Request`.